
-module(reddit_rest_server).

-export([start/0, start/1, stop/0]).

-define(DEFAULT_PORT, 8080).

start() ->
    start(?DEFAULT_PORT).

start(Port) when is_integer(Port), Port > 0, Port < 65536 ->
    case whereis(?MODULE) of
        undefined ->
            Engine = reddit_engine:start_link(),
            unlink(Engine),
            case gen_tcp:listen(Port, [
                binary,
                {packet, http},
                {active, false},
                {reuseaddr, true},
                {backlog, 128}
            ]) of
                {ok, ListenSocket} ->
                    Pid = spawn(fun() -> accept_loop(ListenSocket, Engine) end),
                    register(?MODULE, Pid),
                    io:format(
                        "Reddit REST server listening on port ~p~n",
                        [Port]
                    ),
                    io:format("Engine PID: ~p~n", [Engine]),
                    {ok, Pid};
                {error, Reason} ->
                    reddit_engine:stop(Engine),
                    {error, Reason}
            end;
        _ ->
            {error, already_started}
    end.

stop() ->
    case whereis(?MODULE) of
        undefined ->
            ok;
        Pid ->
            Pid ! stop,
            ok
    end.

accept_loop(ListenSocket, Engine) ->
    receive
        stop ->
            gen_tcp:close(ListenSocket),
            reddit_engine:stop(Engine),
            unregister(?MODULE),
            io:format("Reddit REST server stopped.~n")
    after 0 ->
        case gen_tcp:accept(ListenSocket, 1000) of
            {ok, Socket} ->
                spawn(fun() -> handle_connection(Socket, Engine) end),
                accept_loop(ListenSocket, Engine);
            {error, timeout} ->
                accept_loop(ListenSocket, Engine);
            {error, closed} ->
                ok;
            {error, Reason} ->
                io:format("Accept error: ~p~n", [Reason]),
                accept_loop(ListenSocket, Engine)
        end
    end.

handle_connection(Socket, Engine) ->
    try
        case read_request(Socket) of
            {ok, Method, Target, Body} ->
                io:format("REST ~s ~s~n", [
                    atom_to_list(Method),
                    Target
                ]),
                Response = route(Method, Target, Body, Engine),
                send_response(Socket, Response);
            {error, Reason} ->
                send_response(Socket, {
                    400,
                    #{error => <<"bad_request">>,
                      detail => atom_or_binary(Reason)}
                })
        end
    catch
    Class:CatchReason:Stack ->
        io:format("Request error: ~p:~p~n~p~n", [
            Class, CatchReason, Stack
        ]),
        send_response(Socket, {
            500,
            #{error => <<"internal_server_error">>}
        })
    after
        gen_tcp:close(Socket)
    end.

read_request(Socket) ->
    case gen_tcp:recv(Socket, 0, 5000) of
        {ok, {http_request, Method, Path, _Version}} ->
            case read_headers(Socket, 0) of
                {ok, ContentLength} ->
                    case inet:setopts(Socket, [{packet, raw}]) of
                        ok ->
                            read_body(
                                Socket, Method, Path, ContentLength
                            );
                        Error ->
                            Error
                    end;
                Error ->
                    Error
            end;
        {ok, _Other} ->
            {error, invalid_request};
        Error ->
            Error
    end.

read_headers(Socket, ContentLength) ->
    case gen_tcp:recv(Socket, 0, 5000) of
        {ok, http_eoh} ->
            {ok, ContentLength};
        {ok, {http_header, _Index, Name, _Reserved, Value}} ->
            HeaderName = string:lowercase(
                binary_to_list(header_to_binary(Name))
            ),
            NewLength = case HeaderName of
                "content-length" ->
                    try list_to_integer(
                        binary_to_list(header_to_binary(Value))
                    )
                    catch _:_ -> ContentLength
                    end;
                _ ->
                    ContentLength
            end,
            read_headers(Socket, NewLength);
        {ok, _Other} ->
            read_headers(Socket, ContentLength);
        Error ->
            Error
    end.

read_body(Socket, Method, Path, ContentLength)
        when ContentLength >= 0, ContentLength =< 1048576 ->
    case ContentLength of
        0 ->
            {ok, Method, target_to_binary(Path), #{}};
        _ ->
            case gen_tcp:recv(Socket, ContentLength, 5000) of
                {ok, Body} ->
                    case json:decode(Body) of
                        Decoded when is_map(Decoded) ->
                            {ok, Method, target_to_binary(Path), Decoded};
                        _ ->
                            {error, invalid_json_object}
                    end;
                Error ->
                    Error
            end
    end;
read_body(_Socket, _Method, _Path, _Length) ->
    {error, invalid_content_length}.

target_to_binary({abs_path, Path}) ->
    Path;
target_to_binary(Path) when is_binary(Path) ->
    Path;
target_to_binary(Path) when is_list(Path) ->
    list_to_binary(Path).

header_to_binary(Value) when is_binary(Value) -> Value;
header_to_binary(Value) when is_list(Value) -> list_to_binary(Value);
header_to_binary(Value) when is_atom(Value) ->
    atom_to_binary(Value, utf8).

route(Method, Target, Body, Engine) ->
    Parsed = uri_string:parse(Target),
    Path = maps:get(path, Parsed, <<"/">>),
    Query = parse_query(maps:get(query, Parsed, <<>>)),
    route_path(Method, path_parts(Path), Query, Body, Engine).

parse_query(Query) when is_binary(Query) ->
    parse_query(binary_to_list(Query));

parse_query(Query) when is_list(Query) ->
    maps:from_list([
        {list_to_binary(Key), list_to_binary(Value)}
        || {Key, Value} <- uri_string:dissect_query(Query)
    ]).

path_parts(Path) when is_list(Path) ->
    path_parts(list_to_binary(Path));

path_parts(Path) when is_binary(Path) ->
    [
        Part
        || Part <- binary:split(Path, <<"/">>, [global]),
           Part =/= <<>>
    ].

route_path('GET', [<<"health">>], _Q, _B, _E) ->
    {200, #{status => <<"ok">>}};

route_path('POST', [<<"accounts">>], _Q, Body, E) ->
    call_engine(
        reddit_engine:register_account(E, required(Body, <<"username">>))
    );

route_path('GET', [<<"accounts">>, <<"count">>], _Q, _B, E) ->
    call_engine(reddit_engine:account_count(E));

route_path('POST', [<<"subreddits">>], _Q, B, E) ->
    call_engine(reddit_engine:create_subreddit(
        E, required(B, <<"username">>), required(B, <<"name">>)
    ));

route_path('POST', [<<"subreddits">>, <<"join">>], _Q, B, E) ->
    call_engine(reddit_engine:join_subreddit(
        E, required(B, <<"username">>), required(B, <<"name">>)
    ));

route_path('POST', [<<"subreddits">>, <<"leave">>], _Q, B, E) ->
    call_engine(reddit_engine:leave_subreddit(
        E, required(B, <<"username">>), required(B, <<"name">>)
    ));

route_path('GET', [<<"subreddits">>, Name], _Q, _B, E) ->
    call_engine(reddit_engine:subreddit_info(E, Name));

route_path('POST', [<<"posts">>], _Q, B, E) ->
    call_engine(reddit_engine:create_post(
        E,
        required(B, <<"username">>),
        required(B, <<"subreddit">>),
        required(B, <<"content">>)
    ));

route_path('POST', [<<"posts">>, <<"repost">>], _Q, B, E) ->
    call_engine(reddit_engine:repost(
        E,
        required(B, <<"username">>),
        required_integer(B, <<"post_id">>)
    ));

route_path('GET', [<<"feed">>], Q, _B, E) ->
    call_engine(reddit_engine:get_feed(
        E, query_required(Q, <<"username">>)
    ));

route_path('GET', [<<"search">>], Q, _B, E) ->
    Username = query_required(Q, <<"username">>),
    Term = string:lowercase(query_required(Q, <<"q">>)),
    case reddit_engine:get_feed(E, Username) of
        {ok, Posts} ->
            Matches = [
                P || P <- Posts,
                contains_text(maps:get(content, P, <<>>), Term)
            ],
            {200, #{results => to_json(Matches)}};
        Error ->
            call_engine(Error)
    end;

route_path('GET', [<<"users">>, Username, <<"reposts">>], _Q, _B, E) ->
    call_engine(reddit_engine:get_user_reposts(E, Username));

route_path('POST', [<<"posts">>, PostId, <<"comments">>], _Q, B, E) ->
    ParentId = optional_integer(B, <<"parent_id">>, none),
    call_engine(reddit_engine:add_comment(
        E,
        required(B, <<"username">>),
        binary_to_integer(PostId),
        ParentId,
        required(B, <<"content">>)
    ));

route_path('GET', [<<"posts">>, PostId, <<"comments">>], _Q, _B, E) ->
    call_engine(reddit_engine:get_post_comments(
        E, binary_to_integer(PostId)
    ));

route_path('POST', [<<"posts">>, PostId, <<"vote">>], _Q, B, E) ->
    call_engine(reddit_engine:vote_post(
        E,
        required(B, <<"username">>),
        binary_to_integer(PostId),
        vote_value(required(B, <<"vote">>))
    ));

route_path('GET', [<<"posts">>, PostId, <<"score">>], _Q, _B, E) ->
    call_engine(reddit_engine:get_post_score(
        E, binary_to_integer(PostId)
    ));

route_path('POST', [<<"comments">>, CommentId, <<"vote">>], _Q, B, E) ->
    call_engine(reddit_engine:vote_comment(
        E,
        required(B, <<"username">>),
        binary_to_integer(CommentId),
        vote_value(required(B, <<"vote">>))
    ));

route_path('GET', [<<"comments">>, CommentId, <<"score">>], _Q, _B, E) ->
    call_engine(reddit_engine:get_comment_score(
        E, binary_to_integer(CommentId)
    ));

route_path('GET', [<<"users">>, Username, <<"karma">>], _Q, _B, E) ->
    call_engine(reddit_engine:get_karma(E, Username));

route_path('POST', [<<"messages">>], _Q, B, E) ->
    call_engine(reddit_engine:send_message(
        E,
        required(B, <<"sender">>),
        required(B, <<"recipient">>),
        required(B, <<"content">>)
    ));

route_path('GET', [<<"users">>, Username, <<"inbox">>], _Q, _B, E) ->
    call_engine(reddit_engine:get_inbox(E, Username));

route_path('GET', [<<"users">>, Username, <<"sent">>], _Q, _B, E) ->
    call_engine(reddit_engine:get_sent_messages(E, Username));

route_path('GET', [<<"messages">>, <<"conversation">>], Q, _B, E) ->
    call_engine(reddit_engine:get_conversation(
        E,
        query_required(Q, <<"username">>),
        query_required(Q, <<"other">>)
    ));

route_path('POST', [<<"messages">>, <<"reply">>], _Q, B, E) ->
    call_engine(reddit_engine:reply_to_message(
        E,
        required(B, <<"sender">>),
        required_integer(B, <<"parent_message_id">>),
        required(B, <<"content">>)
    ));

route_path(_Method, _Path, _Q, _B, _E) ->
    {404, #{error => <<"not_found">>}}.

call_engine({ok, Value}) ->
    {200, #{result => to_json(Value)}};
call_engine({error, Reason}) ->
    {400, #{error => atom_or_binary(Reason)}};
call_engine(ok) ->
    {200, #{result => <<"ok">>}};
call_engine(Other) ->
    {200, #{result => to_json(Other)}}.

required(Map, Key) ->
    case maps:get(Key, Map, undefined) of
        undefined -> throw({missing_field, Key});
        Value -> Value
    end.

required_integer(Map, Key) ->
    value_to_integer(required(Map, Key)).

optional_integer(Map, Key, Default) ->
    case maps:get(Key, Map, undefined) of
        undefined -> Default;
        null -> Default;
        Value -> value_to_integer(Value)
    end.

value_to_integer(Value) when is_integer(Value) -> Value;
value_to_integer(Value) when is_binary(Value) ->
    binary_to_integer(Value).

query_required(Query, Key) ->
    case maps:get(Key, Query, undefined) of
        undefined -> throw({missing_query_parameter, Key});
        Value -> Value
    end.

vote_value(<<"upvote">>) -> upvote;
vote_value(<<"downvote">>) -> downvote;
vote_value(upvote) -> upvote;
vote_value(downvote) -> downvote;
vote_value(_) -> invalid_vote.

contains_text(Text, Term) when is_binary(Text) ->
    binary:match(string:lowercase(Text), Term) =/= nomatch;
contains_text(Text, Term) when is_list(Text) ->
    contains_text(list_to_binary(Text), Term);
contains_text(_, _) ->
    false.

to_json(Value) when is_map(Value) ->
    maps:from_list([
        {key_to_binary(K), to_json(V)}
        || {K, V} <- maps:to_list(Value)
    ]);
to_json(Value) when is_list(Value) ->
    [to_json(V) || V <- Value];
to_json(Value) when is_tuple(Value) ->
    [to_json(V) || V <- tuple_to_list(Value)];
to_json(Value) when is_atom(Value),
        Value =/= true, Value =/= false, Value =/= null ->
    atom_to_binary(Value, utf8);
to_json(Value) ->
    Value.

key_to_binary(Key) when is_atom(Key) -> atom_to_binary(Key, utf8);
key_to_binary(Key) when is_binary(Key) -> Key;
key_to_binary(Key) when is_list(Key) -> list_to_binary(Key).

atom_or_binary(Value) when is_atom(Value) ->
    atom_to_binary(Value, utf8);
atom_or_binary(Value) when is_binary(Value) ->
    Value;
atom_or_binary(Value) ->
    iolist_to_binary(io_lib:format("~p", [Value])).

send_response(Socket, {Status, Data}) ->
    Body = iolist_to_binary(json:encode(to_json(Data))),
    Reason = reason_phrase(Status),
    Response = [
        "HTTP/1.1 ", integer_to_list(Status), " ", Reason, "\r\n",
        "Content-Type: application/json\r\n",
        "Content-Length: ", integer_to_list(byte_size(Body)), "\r\n",
        "Connection: close\r\n\r\n",
        Body
    ],
    gen_tcp:send(Socket, Response).

reason_phrase(200) -> "OK";
reason_phrase(400) -> "Bad Request";
reason_phrase(404) -> "Not Found";
reason_phrase(500) -> "Internal Server Error";
reason_phrase(_) -> "OK".
