-module(leveilleur_alert_channel).

-include("leveilleur.hrl").

-callback send(ChannelConfig :: map(), AlertEvent :: map()) -> ok | {error, term()}.

-export([send/3, test/2]).

send(Medium, Config, Event) ->
    try
        (module(Medium)):send(Config, Event)
    catch
        Class:Reason -> {error, {Class, Reason}}
    end.

test(Channel, Event) ->
    send(Channel#alert_channel.medium, Channel#alert_channel.config, Event).

module(email) -> leveilleur_alert_email;
module(ntfy) -> leveilleur_alert_ntfy;
module(webhook) -> leveilleur_alert_webhook.
