-module(leveilleur_parquet_reader).

-include("leveilleur.hrl").
-include_lib("parquer/include/parquer_parquet_types.hrl").

-export([read_file/1, read/1]).

-record(protocol, {module, data}).
-record(t_compact, {transport, read_stack, read_value, write_stack, write_id}).
-record(t_transport, {module, state}).
-record(t_membuffer, {buffer}).

read_file(Path) ->
    case file:read_file(Path) of
        {ok, Binary} -> read(Binary);
        {error, Reason} -> {error, Reason}
    end.

read(<<"PAR1", Body/binary>>) ->
    try
        <<MetadataSize:32/little>> = binary:part(Body, byte_size(Body) - 8, 4),
        MetadataOffset = byte_size(Body) - 8 - MetadataSize,
        Metadata = binary:part(Body, MetadataOffset, MetadataSize),
        {FileMetadata, <<>>} = read_struct(Metadata, 'fileMetaData'),
        {Rows, _Rest} = read_row_groups(FileMetadata#fileMetaData.row_groups, Body, []),
        {ok, [row_to_result(Row) || Row <- Rows]}
    catch
        Class:Reason -> {error, {invalid_parquet, {Class, Reason}}}
    end;
read(_) ->
    {error, invalid_parquet}.

read_row_groups([], Bin, Acc) -> {lists:append(lists:reverse(Acc)), Bin};
read_row_groups([RowGroup | Rest], Bin, Acc) ->
    {Rows, Rest2} = read_row_group(RowGroup, Bin),
    read_row_groups(Rest, Rest2, [Rows | Acc]).

read_row_group(#rowGroup{columns = Columns}, Bin) ->
    {ColumnsData, Rest} = read_columns(Columns, Bin, []),
    {columns_to_rows(ColumnsData), Rest}.

read_columns([], Bin, Acc) -> {lists:reverse(Acc), Bin};
read_columns([Chunk | Rest], Bin, Acc) ->
    Metadata = Chunk#columnChunk.meta_data,
    Size = Metadata#columnMetaData.total_compressed_size,
    <<ColumnBin:Size/binary, Rest2/binary>> = Bin,
    {Path, Values} = read_column(Chunk, ColumnBin),
    read_columns(Rest, Rest2, [{Path, Values} | Acc]).

read_column(#columnChunk{meta_data = Metadata}, Bin) ->
    Path = hd(Metadata#columnMetaData.path_in_schema),
    Type = Metadata#columnMetaData.type,
    {Values, _Dictionary} = read_pages(Bin, Type, #{}, []),
    {Path, Values}.

read_pages(Bin, Type, Dictionary, Acc) ->
    case Bin of
        <<>> -> {lists:reverse(Acc), Dictionary};
        _ ->
            {PageHeader, Compressed, Rest} = read_page(Bin),
            Page = ezstd:decompress(Compressed),
            case PageHeader#pageHeader.type of
                2 ->
                    DictHeader = PageHeader#pageHeader.dictionary_page_header,
                    Values = read_values(Type, Page, DictHeader#dictionaryPageHeader.num_values),
                    read_pages(Rest, Type, maps:from_list(lists:zip(lists:seq(0, length(Values) - 1), Values)), Acc);
                0 ->
                    DataHeader = PageHeader#pageHeader.data_page_header,
                    Values = read_data_values(Type, DataHeader, Page, Dictionary),
                    read_pages(Rest, Type, Dictionary, lists:reverse(Values) ++ Acc)
            end
    end.

read_page(Bin) ->
    {Header, Rest} = read_struct(Bin, 'pageHeader'),
    Size = Header#pageHeader.compressed_page_size,
    <<Compressed:Size/binary, Rest2/binary>> = Rest,
    {Header, Compressed, Rest2}.

read_data_values(_Type, Header, Page, Dictionary) when map_size(Dictionary) > 0 ->
    <<BitWidth, Encoded/binary>> = Page,
    Indices = read_rle_values(BitWidth, Encoded, Header#dataPageHeader.num_values, []),
    [maps:get(Index, Dictionary) || Index <- Indices];
read_data_values(Type, Header, Page, _Dictionary) ->
    read_values(Type, Page, Header#dataPageHeader.num_values).

read_values(Type, Bin, Count) ->
    read_plain_values(Type, Bin, Count, []).

read_plain_values(_Type, _Bin, 0, Acc) -> lists:reverse(Acc);
read_plain_values(Type, Bin, Count, Acc) ->
    {Value, Rest} = read_value(Type, Bin),
    read_plain_values(Type, Rest, Count - 1, [Value | Acc]).

read_value(2, <<Value:64/little-signed, Rest/binary>>) -> {Value, Rest};
read_value(6, <<Size:32/little, Value:Size/binary, Rest/binary>>) -> {Value, Rest}.

read_rle_values(0, _Bin, Count, _Acc) -> lists:duplicate(Count, 0);
read_rle_values(BitWidth, Bin, Count, _Acc) ->
    {Values, _Rest} = read_rle_run(BitWidth, Bin, Count, []),
    Values.

read_rle_run(_BitWidth, Bin, 0, Acc) -> {lists:reverse(Acc), Bin};
read_rle_run(BitWidth, Bin, Count, Acc) ->
    {Header, Rest} = read_varint(Bin, 0, 0),
    case Header band 1 of
        0 ->
            RunLength = Header bsr 1,
            true = RunLength > 0,
            BytesWidth = (BitWidth + 7) div 8,
            <<Value:(BytesWidth * 8)/little-unsigned, Next/binary>> = Rest,
            Take = min(RunLength, Count),
            read_rle_run(BitWidth, Next, Count - Take, lists:duplicate(Take, Value) ++ Acc);
        1 ->
            GroupCount = Header bsr 1,
            true = GroupCount > 0,
            {Packed, Next} = read_packed_groups(BitWidth, Rest, GroupCount, []),
            Take = min(length(Packed), Count),
            {Values, _Padding} = lists:split(Take, Packed),
            read_rle_run(BitWidth, Next, Count - Take, lists:reverse(Values, Acc))
    end.

read_varint(<<Byte, Rest/binary>>, Shift, Acc) when Shift =< 35 ->
    Value = Acc bor ((Byte band 16#7f) bsl Shift),
    case Byte band 16#80 of
        0 -> {Value, Rest};
        _ -> read_varint(Rest, Shift + 7, Value)
    end;
read_varint(_Bin, _Shift, _Acc) ->
    erlang:error(invalid_rle_header).

read_packed_groups(_BitWidth, Bin, 0, Acc) -> {lists:reverse(Acc), Bin};
read_packed_groups(BitWidth, Bin, GroupCount, Acc) ->
    <<Int:(BitWidth * 8)/little-unsigned, Rest/binary>> = Bin,
    Values = unpack8values(Int, BitWidth),
    read_packed_groups(BitWidth, Rest, GroupCount - 1, lists:reverse(Values, Acc)).

unpack8values(Int, BitWidth) ->
    Mask = (1 bsl BitWidth) - 1,
    [((Int bsr (Index * BitWidth)) band Mask) || Index <- lists:seq(0, 7)].

columns_to_rows([{Path, Values} | Rest]) ->
    Rows = [#{Path => Value} || Value <- Values],
    lists:foldl(fun({ColumnPath, Values2}, Acc) ->
        lists:zipwith(fun(Row, Value) -> Row#{ColumnPath => Value} end, Acc, Values2)
    end, Rows, Rest).

row_to_result(Row) ->
    #check_result{
        key = {maps:get(<<"monitor_id">>, Row), maps:get(<<"timestamp_ms">>, Row)},
        status = leveilleur_util:status_atom(maps:get(<<"status">>, Row)),
        latency_ms = maps:get(<<"latency_ms">>, Row),
        reason = maps:get(<<"reason">>, Row),
        metrics = json_value(maps:get(<<"metrics_json">>, Row))
    }.

json_value(Bin) ->
    {ok, Value} = leveilleur_util:json_decode(Bin),
    Value.

read_struct(Bin, Type) ->
    {ok, Transport} = thrift_membuffer_transport:new(Bin),
    {ok, Protocol} = thrift_compact_protocol:new(Transport),
    {Protocol2, {ok, Struct}} = thrift_protocol:read(Protocol, {struct, {'parquer_parquet_types', Type}}),
    #protocol{data = #t_compact{transport = #t_transport{state = #t_membuffer{buffer = Rest}}}} = Protocol2,
    {Struct, Rest}.
