
-module(reddit_rest_client).

-export([
    request/3,
    health/0,
    register_account/1,
    account_count/0,
    create_subreddit/2,
    join_subreddit/2,
    leave_subreddit/2,
    subreddit_info/1,
    create_post/3,
    repost/2,
    get_reposts/1,
    get_feed/1,
    search/2,
    add_comment/3,
    get_comments/1,
    vote_post/3,
    vote_comment/3,
    get_post_score/1,
    get_comment_score/1,
    get_karma/1,
    send_message/3,
    get_inbox/1,
    get_sent_messages/1,
    get_conversation/2,
    reply_to_message/3
]).

-define(BASE_URL, "http://localhost:8080").

%% --------------------------------------------------
%% HTTP request handling
%% --------------------------------------------------

request(Method, Path, Body) ->
    application:ensure_all_started(inets),

    Url = ?BASE_URL ++ Path,
    Headers = [{"Accept", "application/json"}],

    Result =
        case Body of
            none ->
                httpc:request(
                    Method,
                    {Url, Headers},
                    [],
                    []
                );

            _ ->
                JsonBody = json:encode(Body),
                httpc:request(
                    Method,
                    {
                        Url,
                        Headers,
                        "application/json",
                        JsonBody
                    },
                    [],
                    []
                )
        end,

    case Result of
        {ok, {{_Version, StatusCode, _Reason}, _ResponseHeaders, ResponseBody}} ->
            Decoded = decode_response(ResponseBody),

            case StatusCode >= 200 andalso StatusCode < 300 of
                true ->
                    {ok, StatusCode, Decoded};
                false ->
                    {error, StatusCode, Decoded}
            end;

        {error, Reason} ->
            {error, Reason}
    end.

decode_response(ResponseBody) ->
    try
        json:decode(list_to_binary(ResponseBody), [return_maps])
    catch
        _:_ ->
            json:decode(list_to_binary(ResponseBody))
    end.

to_list(Value) when is_binary(Value) ->
    binary_to_list(Value);
to_list(Value) when is_list(Value) ->
    Value;
to_list(Value) when is_atom(Value) ->
    atom_to_list(Value);
to_list(Value) when is_integer(Value) ->
    integer_to_list(Value).

to_binary(Value) when is_binary(Value) ->
    Value;
to_binary(Value) when is_list(Value) ->
    list_to_binary(Value);
to_binary(Value) when is_atom(Value) ->
    atom_to_binary(Value, utf8);
to_binary(Value) when is_integer(Value) ->
    integer_to_binary(Value).

segment(Value) ->
    uri_string:quote(to_list(Value)).

%% --------------------------------------------------
%% Health and accounts
%% --------------------------------------------------

health() ->
    request(get, "/health", none).

register_account(Username) ->
    request(post, "/accounts",
        #{<<"username">> => to_binary(Username)}).

account_count() ->
    request(get, "/accounts/count", none).

%% --------------------------------------------------
%% Subreddits
%% --------------------------------------------------

create_subreddit(Username, Name) ->
    request(post, "/subreddits",
        #{
            <<"username">> => to_binary(Username),
            <<"name">> => to_binary(Name)
        }).

join_subreddit(Username, Name) ->
    request(post, "/subreddits/join",
        #{
            <<"username">> => to_binary(Username),
            <<"name">> => to_binary(Name)
        }).

leave_subreddit(Username, Name) ->
    request(post, "/subreddits/leave",
        #{
            <<"username">> => to_binary(Username),
            <<"name">> => to_binary(Name)
        }).

subreddit_info(Name) ->
    request(get, "/subreddits/" ++ segment(Name), none).

%% --------------------------------------------------
%% Posts and feeds
%% --------------------------------------------------

create_post(Username, Subreddit, Content) ->
    request(post, "/posts",
        #{
            <<"username">> => to_binary(Username),
            <<"subreddit">> => to_binary(Subreddit),
            <<"content">> => to_binary(Content)
        }).

repost(Username, PostId) ->
    request(post, "/posts/repost",
        #{
            <<"username">> => to_binary(Username),
            <<"post_id">> => PostId
        }).

get_reposts(Username) ->
    request(get, "/users/" ++ segment(Username) ++ "/reposts", none).

get_feed(Username) ->
    Query = uri_string:compose_query([
        {"username", to_list(Username)}
    ]),
    request(get, "/feed?" ++ Query, none).

search(Username, QueryText) ->
    Query = uri_string:compose_query([
        {"username", to_list(Username)},
        {"q", to_list(QueryText)}
    ]),
    request(get, "/search?" ++ Query, none).

%% --------------------------------------------------
%% Comments
%% --------------------------------------------------

add_comment(Username, PostId, Content) ->
    request(post,
        "/posts/" ++ to_list(PostId) ++ "/comments",
        #{
            <<"username">> => to_binary(Username),
            <<"content">> => to_binary(Content)
        }).

get_comments(PostId) ->
    request(get,
        "/posts/" ++ to_list(PostId) ++ "/comments",
        none).

%% --------------------------------------------------
%% Voting and scores
%% --------------------------------------------------

vote_post(Username, PostId, Vote) ->
    request(post,
        "/posts/" ++ to_list(PostId) ++ "/vote",
        #{
            <<"username">> => to_binary(Username),
            <<"vote">> => to_binary(Vote)
        }).

vote_comment(Username, CommentId, Vote) ->
    request(post,
        "/comments/" ++ to_list(CommentId) ++ "/vote",
        #{
            <<"username">> => to_binary(Username),
            <<"vote">> => to_binary(Vote)
        }).

get_post_score(PostId) ->
    request(get, "/posts/" ++ to_list(PostId) ++ "/score", none).

get_comment_score(CommentId) ->
    request(get, "/comments/" ++ to_list(CommentId) ++ "/score", none).

get_karma(Username) ->
    request(get, "/users/" ++ segment(Username) ++ "/karma", none).

%% --------------------------------------------------
%% Direct messages
%% --------------------------------------------------

send_message(Sender, Recipient, Content) ->
    request(post, "/messages",
        #{
            <<"sender">> => to_binary(Sender),
            <<"recipient">> => to_binary(Recipient),
            <<"content">> => to_binary(Content)
        }).

get_inbox(Username) ->
    request(get, "/users/" ++ segment(Username) ++ "/inbox", none).

get_sent_messages(Username) ->
    request(get, "/users/" ++ segment(Username) ++ "/sent", none).

get_conversation(Username, OtherUser) ->
    Query = uri_string:compose_query([
        {"username", to_list(Username)},
        {"other", to_list(OtherUser)}
    ]),
    request(get, "/messages/conversation?" ++ Query, none).

reply_to_message(Sender, ParentMessageId, Content) ->
    request(post, "/messages/reply",
        #{
            <<"sender">> => to_binary(Sender),
            <<"parent_message_id">> => ParentMessageId,
            <<"content">> => to_binary(Content)
        }).
