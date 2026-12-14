-module(leveilleur_alert_channel).

-include("leveilleur.hrl").

-callback send(ChannelConfig :: map(), AlertEvent :: map()) -> ok | {error, term()}.

-export([send/3, test/2, with_public_url/1]).

send(Medium, Config, Event) ->
    try
        (module(Medium)):send(Config, with_public_url(Event))
    catch
        Class:Reason -> {error, {Class, Reason}}
    end.

with_public_url(Event) ->
    case leveilleur_store:setting(public_url, <<>>) of
        <<>> -> Event;
        ConfiguredUrl ->
            BaseUrl = string:trim(ConfiguredUrl, trailing, "/"),
            Event#{url => <<BaseUrl/binary, (event_path(Event))/binary>>}
    end.

event_path(#{monitor_id := MonitorId}) -> <<"/monitors/", MonitorId/binary>>;
event_path(_) -> <<>>.

test(Channel, Event) ->
    send(Channel#alert_channel.medium, Channel#alert_channel.config, Event).

module(email) -> leveilleur_alert_email;
module(ntfy) -> leveilleur_alert_ntfy;
module(webhook) -> leveilleur_alert_webhook.
