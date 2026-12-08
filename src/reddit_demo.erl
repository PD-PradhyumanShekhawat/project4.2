
-module(reddit_demo).

-export([run/0]).

run() ->
    io:format("~n========== REDDIT REST API DEMO ==========~n"),

    %% 1. Health check
    show("Health check", reddit_rest_client:health()),

    %% 2. Register users
    show("Register Alice", reddit_rest_client:register_account("alice")),
    show("Register Bob", reddit_rest_client:register_account("bob")),

    %% 3. Create subreddit and join
    show("Create subreddit",
         reddit_rest_client:create_subreddit("alice", "demo")),

    show("Bob joins subreddit",
         reddit_rest_client:join_subreddit("bob", "demo")),

    %% 4. Create posts
    PostId = result_id(
        "Alice creates post",
        reddit_rest_client:create_post(
            "alice", "demo", "Hello from Alice through the REST API!"
        )
    ),

    BobPostId = result_id(
        "Bob creates post",
        reddit_rest_client:create_post(
            "bob", "demo", "Hello from Bob through the REST API!"
        )
    ),

    %% 5. Repost
    show("Bob reposts Alice's post",
         reddit_rest_client:repost("bob", PostId)),

    %% 6. Add comments
    CommentId = result_id(
        "Bob comments on Alice's post",
        reddit_rest_client:add_comment(
            "bob", PostId, "This is a comment from Bob."
        )
    ),

    show("Retrieve comments",
         reddit_rest_client:get_comments(PostId)),

    %% 7. Voting
    show("Bob upvotes Alice's post",
         reddit_rest_client:vote_post("bob", PostId, "upvote")),

    show("Alice upvotes Bob's comment",
         reddit_rest_client:vote_comment("alice", CommentId, "upvote")),

    show("Post score",
         reddit_rest_client:get_post_score(PostId)),

    show("Comment score",
         reddit_rest_client:get_comment_score(CommentId)),

    %% 8. Feeds and search
    show("Alice's feed",
         reddit_rest_client:get_feed("alice")),

    show("Search Alice's feed",
         reddit_rest_client:search("alice", "Hello")),

    show("Bob's reposts",
         reddit_rest_client:get_reposts("bob")),

    %% 9. Karma
    show("Alice's karma",
         reddit_rest_client:get_karma("alice")),

    show("Bob's karma",
         reddit_rest_client:get_karma("bob")),

    %% 10. Direct messages
    MessageId = result_id(
        "Alice sends Bob a message",
        reddit_rest_client:send_message(
            "alice", "bob", "Hello Bob, this is a direct message."
        )
    ),

    show("Bob's inbox",
         reddit_rest_client:get_inbox("bob")),

    show("Alice's sent messages",
         reddit_rest_client:get_sent_messages("alice")),

    show("Conversation between Alice and Bob",
         reddit_rest_client:get_conversation("alice", "bob")),

    %% 11. Reply to message
    show("Bob replies to Alice",
         reddit_rest_client:reply_to_message(
             "bob", MessageId, "Hello Alice, I received your message."
         )),

    show("Updated conversation",
         reddit_rest_client:get_conversation("alice", "bob")),

    %% 12. Subreddit information and account count
    show("Subreddit information",
         reddit_rest_client:subreddit_info("demo")),

    show("Account count",
         reddit_rest_client:account_count()),

    %% 13. Leave subreddit
    show("Bob leaves subreddit",
         reddit_rest_client:leave_subreddit("bob", "demo")),

    %% Keep variables used for demonstration visible
    io:format("~nCreated post IDs: ~p and ~p~n", [PostId, BobPostId]),

    io:format("~n========== DEMO COMPLETED ==========~n"),
    ok.

show(Label, Result) ->
    io:format("~n--- ~s ---~n", [Label]),
    io:format("~p~n", [Result]),
    case Result of
        {ok, Status, _} when Status >= 200, Status < 300 ->
            ok;
        _ ->
            error({demo_operation_failed, Label, Result})
    end.

result_id(Label, Result) ->
    show(Label, Result),
    {ok, _Status, #{<<"result">> := Id}} = Result,
    Id.
