require "spec"
require "http/server"
require "./crest_http_client_di_spec"

private def with_server(handler : HTTP::Server::Context ->, &)
  server = HTTP::Server.new { |ctx| handler.call(ctx) }
  addr = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{addr.port}/feed"
  ensure
    server.close
  end
end

private def client(total : Time::Span, max_body : Int64 = 1_000_000_i64)
  config = Fetcher::RequestConfig.new(
    timeout: Fetcher::TimeoutConfig.new(connect: 2.seconds, read: 2.seconds, total: total),
    content: Fetcher::ContentConfig.new(max_body_size: max_body),
    circuit_breaker: Fetcher::CircuitBreakerConfig.new(enabled: false),
  )
  Fetcher::CrestHttpClient.new(config, Fetcher::MockValidator.new)
end

describe "CrestHttpClient bounded body" do
  it "returns a normal body within limits" do
    with_server(->(ctx : HTTP::Server::Context) { ctx.response.print("hello") }) do |url|
      res = client(5.seconds).get(url)
      res.status_code.should eq 200
      res.body.should eq "hello"
    end
  end

  it "aborts a server that trickles bytes past the total deadline" do
    trickle = ->(ctx : HTTP::Server::Context) do
      20.times do
        ctx.response.print("x")
        ctx.response.flush
        sleep 200.milliseconds
      end
  rescue
    end
    with_server(trickle) do |url|
      started = Time.instant
      expect_raises(Fetcher::TimeoutError) { client(1.second).get(url) }
      (Time.instant - started).should be < 3.seconds
    end
  end

  it "rejects a body larger than max_body_size" do
    big = ->(ctx : HTTP::Server::Context) { ctx.response.print("y" * 50_000) }
    with_server(big) do |url|
      expect_raises(Fetcher::ResponseTooLargeError) { client(5.seconds, 10_000_i64).get(url) }
    end
  end
end
