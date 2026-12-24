-module(leveilleur_static_handler).

%% cowboy_static with a cache-control header. cowboy_rest calls the
%% callbacks on the route's module, so each one is passed on.
%%
%% Asset URLs carry the build version, so files under the current version
%% are cached for good. Any other version (an old node during a rollout,
%% "dev", or the unversioned path) must be checked again each time.

-export([init/2]).
-export([
    malformed_request/2,
    forbidden/2,
    content_types_provided/2,
    charsets_provided/2,
    ranges_provided/2,
    resource_exists/2,
    last_modified/2,
    generate_etag/2,
    get_file/2
]).

init(Req, Opts) ->
    cowboy_static:init(cowboy_req:set_resp_header(<<"cache-control">>, <<"no-cache">>, Req), Opts).

malformed_request(Req, State) -> cowboy_static:malformed_request(Req, State).
forbidden(Req, State) -> cowboy_static:forbidden(Req, State).
content_types_provided(Req, State) -> cowboy_static:content_types_provided(Req, State).
charsets_provided(Req, State) -> cowboy_static:charsets_provided(Req, State).
ranges_provided(Req, State) -> cowboy_static:ranges_provided(Req, State).

resource_exists(Req0, State0) ->
    case cowboy_static:resource_exists(Req0, State0) of
        {true, Req, State} -> {true, cache(Req), State};
        Other -> Other
    end.

last_modified(Req, State) -> cowboy_static:last_modified(Req, State).
generate_etag(Req, State) -> cowboy_static:generate_etag(Req, State).
get_file(Req, State) -> cowboy_static:get_file(Req, State).

%% Only for a file that exists, so a 404 is never kept.
cache(Req) ->
    case {cowboy_req:binding(version, Req), leveilleur_util:asset_version()} of
        {Version, Version} when Version =/= <<"dev">> ->
            cowboy_req:set_resp_header(
                <<"cache-control">>, <<"public, max-age=31536000, immutable">>, Req
            );
        _ ->
            Req
    end.
