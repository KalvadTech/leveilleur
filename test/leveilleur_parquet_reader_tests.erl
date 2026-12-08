-module(leveilleur_parquet_reader_tests).

-include_lib("eunit/include/eunit.hrl").

-include("leveilleur.hrl").

parquet_reader_test_() ->
    [
        {"dictionary encoded round trip", fun dictionary_round_trip/0},
        {"plain encoded round trip", fun plain_round_trip/0}
    ].

dictionary_round_trip() ->
    ?assertMatch(
        {ok, [#check_result{}, #check_result{}]},
        leveilleur_parquet_reader:read(file_with_dictionary(true))
    ).

plain_round_trip() ->
    ?assertMatch(
        {ok, [#check_result{}, #check_result{}]},
        leveilleur_parquet_reader:read(file_with_dictionary(false))
    ).

file_with_dictionary(Enabled) ->
    Writer0 = parquer_writer:new(schema(), #{
        default_compression => {zstd, #{}}, enable_dictionary => Enabled
    }),
    Records = [
        #{
            <<"monitor_id">> => <<"api">>,
            <<"timestamp_ms">> => 1000,
            <<"status">> => <<"up">>,
            <<"latency_ms">> => 12,
            <<"reason">> => <<"ok">>,
            <<"metrics_json">> => <<"{}">>
        },
        #{
            <<"monitor_id">> => <<"api">>,
            <<"timestamp_ms">> => 2000,
            <<"status">> => <<"down">>,
            <<"latency_ms">> => 30,
            <<"reason">> => <<"failed">>,
            <<"metrics_json">> => <<"{\"status_code\":500}">>
        }
    ],
    {IOData1, Writer1} = parquer_writer:write_many(Writer0, Records),
    {IOData2, _Metadata} = parquer_writer:close(Writer1),
    iolist_to_binary([IOData1, IOData2]).

schema() ->
    parquer_schema:root(<<"check_result">>, [
        parquer_schema:string(<<"monitor_id">>, required),
        parquer_schema:int64(<<"timestamp_ms">>, required),
        parquer_schema:string(<<"status">>, required),
        parquer_schema:int64(<<"latency_ms">>, required),
        parquer_schema:string(<<"reason">>, required),
        parquer_schema:string(<<"metrics_json">>, required)
    ]).
