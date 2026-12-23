-module(leveilleur_sentry).
-behaviour(gen_server).

-export([start_link/0, reload/0, capture/1, capture_message/3, validate_dsn/1, sanitize/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start_link() -> gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

reload() -> gen_server:call(?MODULE, reload).

capture(Event) ->
    case whereis(?MODULE) of
        undefined -> ok;
        _ -> gen_server:cast(?MODULE, {event, Event})
    end.

capture_message(Level, Message, Metadata) ->
    Event = #{
        level => Level,
        msg => {string, Message},
        meta => Metadata
    },
    capture(Event).

validate_dsn(Dsn) ->
    try
        {_Endpoint, _Auth} = endpoint(Dsn),
        ok
    catch
        _:_ -> {error, invalid_dsn}
    end.

init([]) ->
    ok = install_handler(),
    {ok, #{
        config => current_config(),
        queue => queue:new(),
        workers => #{}
    }}.

handle_call(reload, _From, State) ->
    {reply, ok, State#{config => current_config()}};
handle_call(_Request, _From, State) -> {reply, ok, State}.

handle_cast({event, Event}, State) ->
    Config = maps:get(config, State),
    case enabled(Config) of
        false -> {noreply, State};
        true ->
            case queue:len(maps:get(queue, State)) >= 100 of
                true ->
                    logger:warning("Sentry queue is full; dropping event"),
                    {noreply, State};
                false ->
                    Job = {event_json(Event, Config), Config},
                    Queue = queue:in(Job, maps:get(queue, State)),
                    {noreply, pump(State#{queue => Queue})}
            end
    end;
handle_cast(_Request, State) -> {noreply, State}.

handle_info(pump, State) -> {noreply, pump(State)};
handle_info({'DOWN', Ref, process, _Pid, _Reason}, State) ->
    Workers = maps:remove(Ref, maps:get(workers, State)),
    {noreply, pump(State#{workers => Workers})};
handle_info(_Info, State) -> {noreply, State}.

pump(#{queue := Queue, workers := Workers, config := Config} = State) ->
    case {queue:is_empty(Queue), map_size(Workers) < 4, enabled(Config)} of
        {false, true, true} ->
            {{value, {Event, JobConfig}}, Rest} = queue:out(Queue),
            {_Pid, Ref} = spawn_monitor(fun() -> deliver(Event, JobConfig) end),
            pump(State#{queue => Rest, workers => Workers#{Ref => true}});
        _ ->
            case enabled(Config) of
                false ->
                    case queue:is_empty(Queue) of
                        true -> State;
                        false -> State#{queue => queue:new()}
                    end;
                _ -> State
            end
    end.

deliver(Event, Config) ->
    try
        {Endpoint, Auth} = endpoint(maps:get(dsn, Config)),
        Headers = [
            {"x-sentry-auth", binary_to_list(Auth)},
            leveilleur_util:user_agent_header()
        ],
        HttpOptions = [
            {timeout, 5000},
            {connect_timeout, 3000},
            {ssl, leveilleur_probe:ssl_options()}
        ],
        case httpc:request(post, {binary_to_list(Endpoint), Headers, "application/x-sentry-envelope", Event}, HttpOptions, [{body_format, binary}]) of
            {ok, {{_, Status, _}, _, _}} when Status >= 200, Status < 300 -> ok;
            {ok, {{_, Status, _}, _, _}} -> logger:warning("Sentry returned HTTP ~b", [Status]);
            {error, Reason} -> logger:warning("Sentry delivery failed: ~0tp", [Reason])
        end
    catch
        Class:CaughtReason -> logger:warning("Sentry delivery failed: ~0tp:~0tp", [Class, CaughtReason])
    end.

current_config() ->
    Defaults = #{
        dsn => <<>>,
        environment => <<"production">>,
        enabled => true
    },
    Config = maps:merge(Defaults, leveilleur_store:setting(sentry, #{})),
    case maps:get(release, Config, <<>>) of
        <<>> -> Config#{release => <<"leveilleur@", (leveilleur_util:version())/binary>>};
        _ -> Config
    end.

enabled(Config) ->
    maps:get(enabled, Config, true) andalso maps:get(dsn, Config, <<>>) =/= <<>> andalso
        validate_dsn(maps:get(dsn, Config)) =:= ok.

event_json(#{level := Level, msg := Msg} = Event, Config) ->
    Metadata = sanitize(maps:get(meta, Event, #{})),
    Message = message(Msg),
    Body = #{
        event_id => event_id(),
        timestamp => leveilleur_util:iso8601(erlang:system_time(millisecond)),
        platform => <<"erlang">>,
        level => sentry_level(Level),
        logger => <<"leveilleur">>,
        server_name => atom_to_binary(node()),
        environment => maps:get(environment, Config),
        release => maps:get(release, Config),
        message => string:slice(Message, 0, 8192),
        tags => #{
            node => atom_to_binary(node()),
            otp_release => leveilleur_util:binary(erlang:system_info(otp_release))
        },
        contexts => #{
            runtime => #{
                name => <<"Erlang/OTP">>,
                version => leveilleur_util:binary(erlang:system_info(otp_release))
            }
        },
        extra => Metadata
    },
    Header = #{event_id => event_id(), sent_at => leveilleur_util:iso8601(erlang:system_time(millisecond))},
    ItemHeader = #{type => <<"event">>},
    iolist_to_binary([
        leveilleur_util:json_encode(Header), <<"\n">>,
        leveilleur_util:json_encode(ItemHeader), <<"\n">>,
        leveilleur_util:json_encode(Body)
    ]).

message({string, Message}) -> leveilleur_util:binary(Message);
message({report, Report}) -> leveilleur_util:format_reason(sanitize(Report));
message({Format, Args}) -> iolist_to_binary(io_lib:format(Format, sanitize(Args)));
message(Other) -> leveilleur_util:format_reason(sanitize(Other)).

sanitize(Map) when is_map(Map) ->
    maps:fold(fun(Key, Value, Acc) ->
        case sensitive_key(Key) of
            true -> Acc#{Key => <<"[filtered]">>};
            false -> Acc#{Key => sanitize(Value)}
        end
    end, #{}, Map);
sanitize(List) when is_list(List) -> [sanitize(Value) || Value <- List];
sanitize(Tuple) when is_tuple(Tuple) ->
    leveilleur_util:format_reason(list_to_tuple([sanitize(Value) || Value <- tuple_to_list(Tuple)]));
sanitize(Pid) when is_pid(Pid) -> leveilleur_util:format_reason(Pid);
sanitize(Ref) when is_reference(Ref) -> leveilleur_util:format_reason(Ref);
sanitize(Fun) when is_function(Fun) -> leveilleur_util:format_reason(Fun);
sanitize(Value) -> Value.

sensitive_key(Key) ->
    Lower = string:lowercase(leveilleur_util:binary(Key)),
    lists:any(fun(Part) -> binary:match(Lower, Part) =/= nomatch end, [
        <<"password">>,
        <<"secret">>,
        <<"token">>,
        <<"authorization">>,
        <<"cookie">>,
        <<"dsn">>,
        <<"api_key">>,
        <<"api-key">>
    ]).

sentry_level(debug) -> <<"debug">>;
sentry_level(info) -> <<"info">>;
sentry_level(notice) -> <<"info">>;
sentry_level(warning) -> <<"warning">>;
sentry_level(error) -> <<"error">>;
sentry_level(critical) -> <<"fatal">>;
sentry_level(alert) -> <<"fatal">>;
sentry_level(emergency) -> <<"fatal">>;
sentry_level(_) -> <<"error">>.

event_id() -> binary:encode_hex(crypto:strong_rand_bytes(16)).

endpoint(Dsn) when is_binary(Dsn) ->
    Parsed = uri_string:parse(Dsn),
    #{scheme := Scheme, host := Host, userinfo := UserInfo, path := Path} = Parsed,
    true = Scheme =:= <<"https">> orelse Scheme =:= <<"http">>,
    true = byte_size(Host) > 0,
    Segments = [Segment || Segment <- binary:split(Path, <<"/">>, [global, trim_all]), Segment =/= <<>>],
    [Project | PrefixReversed] = lists:reverse(Segments),
    Prefix = case lists:reverse(PrefixReversed) of
        [] -> <<>>;
        Parts -> <<"/", (iolist_to_binary(lists:join(<<"/">>, Parts)))/binary>>
    end,
    EndpointPath = <<Prefix/binary, "/api/", Project/binary, "/envelope/">>,
    Base = maps:with([scheme, host, port], Parsed),
    Endpoint = uri_string:recompose(Base#{path => EndpointPath}),
    [PublicKey | SecretParts] = binary:split(UserInfo, <<":">>),
    true = byte_size(PublicKey) > 0,
    Secret = case SecretParts of
        [] -> <<>>;
        _ -> <<",sentry_secret=", (hd(SecretParts))/binary>>
    end,
    Auth = <<"Sentry sentry_version=7,sentry_key=", PublicKey/binary, Secret/binary>>,
    {iolist_to_binary(Endpoint), Auth}.

install_handler() ->
    case logger:add_handler(leveilleur_sentry, leveilleur_sentry_logger, #{}) of
        ok -> ok;
        {error, {already_exist, leveilleur_sentry}} -> ok;
        {error, Reason} -> {error, Reason}
    end.
