-module(leveilleur_cron).

-export([parse/1, next/2]).

parse(Input) ->
    try
        Expression = leveilleur_util:binary(Input),
        case binary:split(string:trim(Expression), <<" ">>, [global, trim_all]) of
            [Minute, Hour, Day, Month, Weekday] ->
                {ok, #{
                    minute => field(Minute, 0, 59, <<"minute">>),
                    hour => field(Hour, 0, 23, <<"hour">>),
                    day => field(Day, 1, 31, <<"day of month">>),
                    month => field(Month, 1, 12, <<"month">>),
                    weekday => weekday(field(Weekday, 0, 7, <<"day of week">>))
                }};
            _ -> {error, <<"must have five fields">>}
        end
    catch
        throw:{invalid_cron, Message} -> {error, Message};
        _:_ -> {error, <<"is invalid">>}
    end.

next(Expression, FromMs) ->
    case parse(Expression) of
        {ok, Cron} ->
            Start = (FromMs div 60000 + 1) * 60000,
            next_minute(Cron, Start, 8 * 366 * 24 * 60);
        {error, _} = Error -> Error
    end.

next_minute(_Cron, _Time, 0) -> {error, <<"has no run time in the next eight years">>};
next_minute(Cron, Time, Remaining) ->
    DateTime = calendar:gregorian_seconds_to_datetime(epoch_seconds() + Time div 1000),
    case matches(Cron, DateTime) of
        true -> {ok, Time};
        false -> next_minute(Cron, Time + 60000, Remaining - 1)
    end.

matches(Cron, {{Year, Month, Day} = Date, {Hour, Minute, _}}) ->
    lists:member(Minute, values(minute, Cron)) andalso
        lists:member(Hour, values(hour, Cron)) andalso
        lists:member(Month, values(month, Cron)) andalso
        day_matches(Cron, Day, calendar:day_of_the_week(Date) rem 7, calendar:valid_date(Year, Month, Day)).

day_matches(_Cron, _Day, _Weekday, false) -> false;
day_matches(Cron, Day, Weekday, true) ->
    DayField = maps:get(day, Cron),
    WeekdayField = maps:get(weekday, Cron),
    DayMatch = lists:member(Day, element(1, DayField)),
    WeekdayMatch = lists:member(Weekday, element(1, WeekdayField)),
    case {wildcard(DayField), wildcard(WeekdayField)} of
        {true, true} -> true;
        {true, false} -> WeekdayMatch;
        {false, true} -> DayMatch;
        {false, false} -> DayMatch orelse WeekdayMatch
    end.

values(Key, Cron) -> element(1, maps:get(Key, Cron)).

wildcard({_Values, Wildcard}) -> Wildcard.

field(Input, Min, Max, Name) ->
    Parts = binary:split(Input, <<",">>, [global, trim_all]),
    Wildcards = [Part || Part <- Parts, Part =:= <<"*">>],
    case {Parts, Wildcards} of
        {[], _} -> invalid(Name);
        {[_], _} -> ok;
        {_, [_ | _]} -> invalid(Name);
        _ -> ok
    end,
    Values = lists:usort(lists:append([part_values(Part, Min, Max, Name) || Part <- Parts])),
    {Values, Input =:= <<"*">>}.

part_values(Part, Min, Max, Name) ->
    {Base, Step} = case binary:split(Part, <<"/">>, [global, trim_all]) of
        [Single] -> {Single, 1};
        [Range, StepInput] -> {Range, positive_integer(StepInput, Name)};
        _ -> invalid(Name)
    end,
    case Base of
        <<"*">> -> sequence(Min, Max, Step);
        _ ->
            case binary:split(Base, <<"-">>, [global, trim_all]) of
                [First, Last] ->
                    Low = bounded_integer(First, Min, Max, Name),
                    High = bounded_integer(Last, Min, Max, Name),
                    case Low =< High of
                        true -> sequence(Low, High, Step);
                        false -> invalid(Name)
                    end;
                [Only] when Step =:= 1 -> [bounded_integer(Only, Min, Max, Name)];
                _ -> invalid(Name)
            end
    end.

positive_integer(Input, Name) ->
    case integer(Input) of
        Value when Value > 0 -> Value;
        _ -> invalid(Name)
    end.

bounded_integer(Input, Min, Max, Name) ->
    case integer(Input) of
        Value when Value >= Min, Value =< Max -> Value;
        _ -> invalid(Name)
    end.

integer(Input) ->
    try binary_to_integer(Input) catch _:_ -> invalid end.

sequence(Min, Max, Step) when Min =< Max -> [Min | sequence(Min + Step, Max, Step)];
sequence(_Min, _Max, _Step) -> [].

weekday({Values, Wildcard}) -> {lists:usort([Value rem 7 || Value <- Values]), Wildcard}.

invalid(Name) -> erlang:throw({invalid_cron, <<Name/binary, " is invalid">>}).

epoch_seconds() -> calendar:datetime_to_gregorian_seconds({{1970, 1, 1}, {0, 0, 0}}).
