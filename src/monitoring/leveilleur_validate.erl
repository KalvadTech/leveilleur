-module(leveilleur_validate).

-include("leveilleur.hrl").

-export([project/2, monitor/2, channel/2, rule/2, rule/3, scopes/1, slug/1, url/2, public_url/1, ca_file/1]).

project(Input, undefined) ->
    Slug = slug(required(<<"slug">>, maps:get(<<"slug">>, Input, undefined))),
    project_record(Input, #project{slug = Slug});
project(Input, #project{} = Existing) ->
    project_record(Input, Existing).

project_record(Input, Existing) ->
    Name = required(<<"name">>, value(name, Input, Existing#project.name)),
    #project{
        slug = Existing#project.slug,
        name = Name,
        public = boolean(value(public, Input, Existing#project.public)),
        display_mode = display_mode(value(display_mode, Input, Existing#project.display_mode))
    }.

monitor(Input, undefined) ->
    Id = leveilleur_util:id(),
    monitor_record(Input, #monitor{id = Id});
monitor(Input, #monitor{} = Existing) ->
    monitor_record(Input, Existing).

monitor_record(Input, Existing) ->
    Name = required(<<"name">>, value(name, Input, Existing#monitor.name)),
    ProjectSlug = slug(value(project_slug, Input, Existing#monitor.project_slug)),
    case leveilleur_store:read(project, ProjectSlug) of
        {ok, _} -> ok;
        {error, not_found} -> invalid(<<"project_slug">>, <<"project does not exist">>)
    end,
    Type = monitor_type(value(type, Input, Existing#monitor.type)),
    ConfigInput = value(config, Input, Existing#monitor.config),
    Config = monitor_config(Type, ConfigInput, Existing#monitor.config),
    Interval = bounded(value(interval_ms, Input, Existing#monitor.interval_ms), 1000, 86400000, <<"interval_ms">>),
    Timeout = bounded(value(timeout_ms, Input, Existing#monitor.timeout_ms), 100, 120000, <<"timeout_ms">>),
    #monitor{
        id = Existing#monitor.id,
        project_slug = ProjectSlug,
        name = Name,
        type = Type,
        config = Config,
        interval_ms = Interval,
        timeout_ms = Timeout,
        show_on_status_page = boolean(value(show_on_status_page, Input, Existing#monitor.show_on_status_page)),
        enabled = boolean(value(enabled, Input, Existing#monitor.enabled))
    }.

channel(Input, undefined) ->
    channel_record(Input, #alert_channel{id = leveilleur_util:id()});
channel(Input, #alert_channel{} = Existing) ->
    channel_record(Input, Existing).

channel_record(Input, Existing) ->
    Medium = medium(value(medium, Input, Existing#alert_channel.medium)),
    ConfigInput = value(config, Input, Existing#alert_channel.config),
    Config = channel_config(Medium, ConfigInput, Existing#alert_channel.config),
    #alert_channel{
        id = Existing#alert_channel.id,
        name = required(<<"name">>, value(name, Input, Existing#alert_channel.name)),
        medium = Medium,
        config = Config
    }.

rule(Input, Existing) ->
    rule(Input, Existing, true).

rule(Input, undefined, CheckMonitor) ->
    rule_record(Input, #alert_rule{id = leveilleur_util:id()}, CheckMonitor);
rule(Input, #alert_rule{} = Existing, CheckMonitor) ->
    rule_record(Input, Existing, CheckMonitor).

rule_record(Input, Existing, CheckMonitor) ->
    MonitorId = value(monitor_id, Input, Existing#alert_rule.monitor_id),
    ChannelId = value(channel_id, Input, Existing#alert_rule.channel_id),
    case CheckMonitor of
        true ->
            case leveilleur_store:read(monitor, MonitorId) of
                {ok, _} -> ok;
                {error, not_found} -> invalid(<<"monitor_id">>, <<"monitor does not exist">>)
            end;
        false -> ok
    end,
    case leveilleur_store:read(alert_channel, ChannelId) of
        {ok, _} -> ok;
        {error, not_found} -> invalid(<<"channel_id">>, <<"alert channel does not exist">>)
    end,
    #alert_rule{
        id = Existing#alert_rule.id,
        monitor_id = MonitorId,
        channel_id = ChannelId,
        trigger_on = triggers(value(trigger_on, Input, Existing#alert_rule.trigger_on)),
        failure_threshold = bounded(value(failure_threshold, Input, Existing#alert_rule.failure_threshold), 1, 100, <<"failure_threshold">>),
        notify_recovery = boolean(value(notify_recovery, Input, Existing#alert_rule.notify_recovery)),
        repeat_every_ms = bounded(value(repeat_every_ms, Input, Existing#alert_rule.repeat_every_ms), 0, 31622400000, <<"repeat_every_ms">>)
    }.

scopes(Input) ->
    case leveilleur_util:scope_atoms(Input) of
        [] -> invalid(<<"scopes">>, <<"at least one of read, write, admin is required">>);
        Scopes -> Scopes
    end.

slug(Value) when is_binary(Value) ->
    case re:run(Value, <<"^[a-z0-9][a-z0-9-]{0,62}$">>, [{capture, none}]) of
        match -> Value;
        nomatch -> invalid(<<"slug">>, <<"use lowercase letters, digits, and hyphens">>)
    end;
slug(_) -> invalid(<<"slug">>, <<"must be a string">>).

url(Value, Field) when is_binary(Value) ->
    try uri_string:parse(Value) of
        #{scheme := Scheme, host := Host} when (Scheme =:= <<"http">> orelse Scheme =:= <<"https">>) andalso byte_size(Host) > 0 -> Value;
        _ -> invalid(Field, <<"must be an absolute HTTP or HTTPS URL">>)
    catch
        _:_ -> invalid(Field, <<"must be an absolute HTTP or HTTPS URL">>)
    end;
url(_, Field) -> invalid(Field, <<"must be a URL string">>).

public_url(Value) when is_binary(Value) ->
    case string:trim(Value) of
        <<>> -> <<>>;
        Trimmed -> string:trim(url(Trimmed, <<"public_url">>), trailing, "/")
    end;
public_url(_) -> invalid(<<"public_url">>, <<"must be a URL string">>).

monitor_config(http, Input, Previous) when is_map(Input) ->
    Expected = expected_status(value(expected_status, Input, 200)),
    #{
        url => url(value(url, Input, undefined), <<"url">>),
        method => method(value(method, Input, get)),
        expected_status => Expected,
        headers => headers(value(headers, Input, #{}), maps:get(headers, Previous, #{})),
        body_contains => optional_binary(value(body_contains, Input, <<>>)),
        body => optional_binary(value(body, Input, <<>>)),
        content_type => optional_binary(value(content_type, Input, <<"application/octet-stream">>)),
        follow_redirects => boolean(value(follow_redirects, Input, false))
    };
monitor_config(tls_cert, Input, _Previous) when is_map(Input) ->
    Host = required(<<"host">>, value(host, Input, undefined)),
    WarnDays = bounded(value(warn_days, Input, 14), 0, 3650, <<"warn_days">>),
    CriticalDays = bounded(value(critical_days, Input, 3), 0, 3650, <<"critical_days">>),
    case CriticalDays =< WarnDays of
        true -> ok;
        false -> invalid(<<"critical_days">>, <<"must not exceed warn_days">>)
    end,
    #{
        host => Host,
        resolve_to => resolve_to(value(resolve_to, Input, undefined)),
        port => bounded(value(port, Input, 443), 1, 65535, <<"port">>),
        warn_days => WarnDays,
        critical_days => CriticalDays
    };
monitor_config(tcp, Input, _Previous) when is_map(Input) ->
    #{
        host => required(<<"host">>, value(host, Input, undefined)),
        port => bounded(value(port, Input, 0), 1, 65535, <<"port">>),
        banner_contains => optional_binary(value(banner_contains, Input, <<>>))
    };
monitor_config(dns, Input, _Previous) when is_map(Input) ->
    #{
        name => required(<<"name">>, value(name, Input, undefined)),
        query_type => dns_query_type(value(query_type, Input, a)),
        expected => dns_expected(value(expected, Input, [])),
        server => optional_ip(value(server, Input, undefined), <<"server">>),
        port => bounded(value(port, Input, 53), 1, 65535, <<"port">>)
    };
monitor_config(leveilleur_node, Input, Previous) when is_map(Input) ->
    BaseUrl = url(value(url, Input, undefined), <<"url">>),
    ApiKey = required(<<"api_key">>, secret(value(api_key, Input, undefined), api_key, Previous)),
    #{
        url => string:trim(BaseUrl, trailing, "/"),
        api_key => ApiKey
    };
monitor_config(_, _, _) -> invalid(<<"config">>, <<"must be an object">>).

channel_config(email, Input, Previous) ->
    maps:filter(fun
        (tls_hostname, <<>>) -> false;
        (tls_ca_file, <<>>) -> false;
        (_, _) -> true
    end, #{
        relay => required(<<"relay">>, value(relay, Input, undefined)),
        port => bounded(value(port, Input, 587), 1, 65535, <<"port">>),
        from => required(<<"from">>, value(from, Input, undefined)),
        to => recipients(value(to, Input, undefined)),
        username => optional_binary(value(username, Input, <<>>)),
        password => secret(value(password, Input, undefined), password, Previous),
        tls => tls_mode(value(tls, Input, if_available)),
        ssl => boolean(value(ssl, Input, false)),
        tls_hostname => optional_binary(
            value(tls_hostname, Input, maps:get(tls_hostname, Previous, <<>>))
        ),
        tls_ca_file => ca_file(value(tls_ca_file, Input, maps:get(tls_ca_file, Previous, <<>>)))
    });
channel_config(ntfy, Input, Previous) ->
    #{
        url => url(value(url, Input, undefined), <<"url">>),
        token => secret(value(token, Input, undefined), token, Previous),
        priority => optional_binary(value(priority, Input, <<"default">>)),
        tags => optional_binary(value(tags, Input, <<"chart_with_upwards_trend">>))
    };
channel_config(webhook, Input, Previous) ->
    #{
        url => url(value(url, Input, undefined), <<"url">>),
        headers => headers(value(headers, Input, #{}), maps:get(headers, Previous, #{}))
    }.

resolve_to(Value) -> optional_ip(Value, <<"resolve_to">>).

ca_file(Value) ->
    Path = optional_binary(Value),
    case Path of
        <<>> ->
            <<>>;
        _ ->
            case file:open(binary_to_list(Path), [read]) of
                {ok, Device} ->
                    ok = file:close(Device),
                    Path;
                {error, _} ->
                    invalid(<<"tls_ca_file">>, <<"file is not readable">>)
            end
    end.

optional_ip(undefined, _Field) -> undefined;
optional_ip(<<>>, _Field) -> undefined;
optional_ip(Value, Field) when is_binary(Value) ->
    case inet:parse_address(binary_to_list(Value)) of
        {ok, _Ip} -> Value;
        {error, _} -> invalid(Field, <<"must be a valid IPv4 or IPv6 address">>)
    end;
optional_ip(_, Field) -> invalid(Field, <<"must be a valid IPv4 or IPv6 address">>).

dns_expected(Value) when is_binary(Value) ->
    dns_expected([string:trim(Item) || Item <- binary:split(Value, <<",">>, [global]), string:trim(Item) =/= <<>>]);
dns_expected(Value) when is_list(Value) ->
    [required(<<"expected">>, Item) || Item <- Value];
dns_expected(_) -> invalid(<<"expected">>, <<"must be a list of expected DNS answers">>).

dns_query_type(<<"A">>) -> a;
dns_query_type(<<"AAAA">>) -> aaaa;
dns_query_type(<<"CNAME">>) -> cname;
dns_query_type(<<"MX">>) -> mx;
dns_query_type(<<"NS">>) -> ns;
dns_query_type(<<"TXT">>) -> txt;
dns_query_type(Value) when Value =:= a; Value =:= aaaa; Value =:= cname; Value =:= mx; Value =:= ns; Value =:= txt -> Value;
dns_query_type(_) -> invalid(<<"query_type">>, <<"supported DNS query types are A, AAAA, CNAME, MX, NS, and TXT">>).

secret(undefined, Key, Previous) -> maps:get(Key, Previous, <<>>);
secret(<<"********">>, Key, Previous) -> maps:get(Key, Previous, <<>>);
secret(Value, _Key, _Previous) -> optional_binary(Value).

recipients(Value) when is_binary(Value) ->
    recipients([string:trim(V) || V <- binary:split(Value, <<",">>, [global]), string:trim(V) =/= <<>>]);
recipients(Value) when is_list(Value), Value =/= [] ->
    [required(<<"to">>, V) || V <- Value];
recipients(_) -> invalid(<<"to">>, <<"at least one recipient is required">>).

expected_status(Value) when is_integer(Value), Value >= 100, Value =< 599 -> Value;
expected_status(Value) when is_list(Value), Value =/= [] ->
    [expected_status(V) || V <- Value];
expected_status(_) -> invalid(<<"expected_status">>, <<"use an HTTP status code or a list of codes">>).

method(<<"GET">>) -> get;
method(<<"HEAD">>) -> head;
method(<<"POST">>) -> post;
method(<<"PUT">>) -> put;
method(<<"PATCH">>) -> patch;
method(<<"DELETE">>) -> delete;
method(get) -> get;
method(head) -> head;
method(post) -> post;
method(put) -> put;
method(patch) -> patch;
method(delete) -> delete;
method(_) -> invalid(<<"method">>, <<"unsupported HTTP method">>).

monitor_type(<<"http">>) -> http;
monitor_type(http) -> http;
monitor_type(<<"tls_cert">>) -> tls_cert;
monitor_type(<<"tls">>) -> tls_cert;
monitor_type(tls_cert) -> tls_cert;
monitor_type(<<"tcp">>) -> tcp;
monitor_type(tcp) -> tcp;
monitor_type(<<"dns">>) -> dns;
monitor_type(dns) -> dns;
monitor_type(<<"leveilleur_node">>) -> leveilleur_node;
monitor_type(<<"leveilleur">>) -> leveilleur_node;
monitor_type(leveilleur_node) -> leveilleur_node;
monitor_type(_) -> invalid(<<"type">>, <<"supported types are http, tls_cert, tcp, dns, and leveilleur_node">>).

medium(<<"email">>) -> email;
medium(email) -> email;
medium(<<"ntfy">>) -> ntfy;
medium(ntfy) -> ntfy;
medium(<<"webhook">>) -> webhook;
medium(webhook) -> webhook;
medium(_) -> invalid(<<"medium">>, <<"supported media are email, ntfy, and webhook">>).

display_mode(<<"grid">>) -> grid;
display_mode(grid) -> grid;
display_mode(<<"list">>) -> list;
display_mode(list) -> list;
display_mode(<<"uptime_bars">>) -> uptime_bars;
display_mode(uptime_bars) -> uptime_bars;
display_mode(<<"bars">>) -> uptime_bars;
display_mode(_) -> invalid(<<"display_mode">>, <<"use grid, list, or uptime_bars">>).

tls_mode(<<"always">>) -> always;
tls_mode(always) -> always;
tls_mode(<<"never">>) -> never;
tls_mode(never) -> never;
tls_mode(<<"if_available">>) -> if_available;
tls_mode(if_available) -> if_available;
tls_mode(_) -> invalid(<<"tls">>, <<"use always, never, or if_available">>).

triggers(Value) when is_list(Value), Value =/= [] ->
    lists:usort([trigger(V) || V <- Value]);
triggers(_) -> invalid(<<"trigger_on">>, <<"use a non-empty list containing down or warn">>).

trigger(<<"down">>) -> down;
trigger(down) -> down;
trigger(<<"warn">>) -> warn;
trigger(warn) -> warn;
trigger(_) -> invalid(<<"trigger_on">>, <<"only down and warn can trigger alerts">>).

string_map(Value) when is_map(Value) ->
    maps:from_list([{leveilleur_util:binary(K), optional_binary(V)} || {K, V} <- maps:to_list(Value)]);
string_map(_) -> invalid(<<"headers">>, <<"must be an object">>).

headers(Value, Previous) ->
    Current = string_map(Value),
    maps:map(fun(Key, Item) ->
        Lower = string:lowercase(Key),
        Sensitive = lists:member(Lower, [<<"authorization">>, <<"proxy-authorization">>, <<"x-api-key">>]),
        case Sensitive andalso Item =:= <<"********">> of
            true -> maps:get(Key, Previous, Item);
            false -> Item
        end
    end, Current).

required(Field, Value) when is_binary(Value) ->
    Trimmed = string:trim(Value),
    case Trimmed of
        <<>> -> invalid(Field, <<"is required">>);
        _ when byte_size(Trimmed) > 4096 -> invalid(Field, <<"is too long">>);
        _ -> Trimmed
    end;
required(Field, _) -> invalid(Field, <<"is required">>).

optional_binary(Value) when is_binary(Value) -> Value;
optional_binary(Value) when is_atom(Value); is_integer(Value); is_list(Value) -> leveilleur_util:binary(Value);
optional_binary(_) -> <<>>.

boolean(Value) -> leveilleur_util:boolean(Value).

bounded(Value, Min, Max, Field) ->
    Integer = leveilleur_util:integer(Value, Min - 1),
    case Integer >= Min andalso Integer =< Max of
        true -> Integer;
        false -> invalid(Field, iolist_to_binary(io_lib:format("must be between ~b and ~b", [Min, Max])))
    end.

value(Key, Input, Default) -> leveilleur_util:get(Key, Input, Default).

invalid(Field, Message) -> erlang:throw({invalid, Field, Message}).
