require 'coverage'
Coverage.start
require 'minitest/autorun'
require 'json'
require 'socket'
require 'stringio'
require 'tmpdir'
require 'fileutils'
require_relative '../main'

# Tiny HTTP stub: answers each request with routes[path] => [status, body hash].
class StubApi
  attr_reader :requests, :url

  def initialize(routes)
    @routes = routes
    @requests = []
    @server = TCPServer.new('127.0.0.1', 0)
    @url = "http://127.0.0.1:#{@server.addr[1]}"
    @thread = Thread.new { loop { handle(@server.accept) } }
  end

  def handle(sock)
    line = sock.gets.to_s
    headers = {}
    while (h = sock.gets) && h != "\r\n"
      k, v = h.split(':', 2)
      headers[k.downcase] = v.strip
    end
    path = line.split(' ')[1]
    @requests << { path: path, auth: headers['authorization'] }
    status, body = @routes.fetch(path.split('?').first, [404, { title: 'Not Found', detail: 'No such app.' }])
    payload = body.to_json
    sock.write "HTTP/1.1 #{status} X\r\nContent-Type: application/json\r\n" \
               "Content-Length: #{payload.bytesize}\r\nConnection: close\r\n\r\n#{payload}"
    sock.close
  end

  def stop
    @thread.kill
    @server.close
  end
end

class TestMain < Minitest::Test
  APP = '11111111-2222-3333-4444-555555555555'.freeze
  SCORE = { overall: 64, metadata: 20, ratings: 22, conversion: 14, conversionIsProxy: true,
            grade: 'C', platform: 'iOS', recommendations: [] }.freeze
  RECS = { items: [
    { id: 'a', status: 'done', priority: 'critical', title: 'Already done', why: 'x' },
    { id: 'b', status: 'open', priority: 'low', title: 'Low one', why: 'Minor.' },
    { id: 'c', status: 'open', priority: 'critical', title: 'Fill the subtitle', why: 'w ' * 120 },
    { id: 'd', status: 'discarded', priority: 'high', title: 'Thrown away', why: 'x' },
    { id: 'e', status: 'resolved', priority: 'high', title: 'Gone', why: 'x' }
  ], generatedAt: nil }.freeze

  def ok_routes
    { "/api/public/v1/apps/#{APP}/aso-score" => [200, SCORE],
      "/api/public/v1/apps/#{APP}/recommendations" => [200, RECS] }
  end

  def run_step(routes, extra = {})
    @api = StubApi.new(routes)
    @dir = Dir.mktmpdir
    env = { 'api_key' => 'asosk_live_SECRET', 'app_id' => APP, 'country' => 'us',
            'base_url' => @api.url, 'PATH' => @dir, 'CM_ENV' => File.join(@dir, 'cm.env') }.merge(extra)
    env.delete_if { |_, v| v.nil? }
    out = StringIO.new
    code = AsoscanStep.run(env, out)
    [code, out.string]
  end

  def teardown
    @api&.stop
    FileUtils.rm_rf(@dir) if @dir
  end

  def test_happy_path_prints_score_and_only_open_recs_sorted
    code, log = run_step(ok_routes)
    assert_equal 0, code
    assert_includes log, 'ASOScan ASO score (iOS): 64/100, grade C'
    assert_includes log, 'Conversion  14/25 (proxy)'
    assert_includes log, 'listing coverage'
    assert_includes log, 'Open ASO recommendations: 2'
    assert_operator log.index('Fill the subtitle'), :<, log.index('Low one')
    refute_includes log, 'Already done'
    refute_includes log, 'Thrown away'
    refute_includes log, 'Gone'
    assert_includes log, '...'
    assert_includes log, "#{@api.url}/apps/#{APP}/metadata/recommendations"
    refute_includes log, 'SECRET'
    assert_equal "ASOSCAN_SCORE=64\nASOSCAN_OPEN_RECOMMENDATIONS=2\n", File.read(File.join(@dir, 'cm.env'))
    assert(@api.requests.all? { |r| r[:auth] == 'Bearer asosk_live_SECRET' })
    assert(@api.requests.all? { |r| r[:path].end_with?('?country=us') })
  end

  def test_appcircle_env_file_wins_over_codemagic
    dir = Dir.mktmpdir
    ac = File.join(dir, 'ac.env')
    code, = run_step(ok_routes, 'AC_ENV_FILE_PATH' => ac, 'api_key' => nil, 'AC_ASOSCAN_API_KEY' => 'k')
    assert_equal 0, code
    assert_includes File.read(ac), 'ASOSCAN_OPEN_RECOMMENDATIONS=2'
    refute File.exist?(File.join(@dir, 'cm.env'))
  ensure
    FileUtils.rm_rf(dir)
  end

  def test_bitrise_envman_used_when_on_path
    skip 'envman stub needs a POSIX shell' if Gem.win_platform?
    @dir = Dir.mktmpdir
    envman = File.join(@dir, 'envman')
    File.write(envman, "#!/bin/sh\necho \"$@\" >> \"#{@dir}/envman.log\"\n")
    File.chmod(0o755, envman)
    @api = StubApi.new(ok_routes)
    code = AsoscanStep.run({ 'api_key' => 'k', 'app_id' => APP, 'base_url' => @api.url, 'PATH' => @dir }, StringIO.new)
    assert_equal 0, code
    assert_includes File.read(File.join(@dir, 'envman.log')), 'add --key ASOSCAN_SCORE --value 64'
    refute(@api.requests.any? { |r| r[:path].include?('country') })
  end

  def test_missing_key_exits_1_without_calling_api
    code, log = run_step(ok_routes, 'api_key' => nil)
    assert_equal 1, code
    assert_includes log, 'missing required input api_key'
    assert_empty @api.requests
  end

  def test_wrong_app_id_404_prints_problem_and_exits_0
    code, log = run_step({}, 'app_id' => 'not-mine')
    assert_equal 0, code
    assert_includes log, '@@[error] ASOScan: HTTP 404 Not Found: No such app.'
    assert_includes log, 'The release continues.'
  end

  def test_402_credits_exhausted_exits_0
    routes = { "/api/public/v1/apps/#{APP}/aso-score" => [402, { title: 'Payment Required', detail: 'Monthly credit allowance exhausted.' }] }
    code, log = run_step(routes)
    assert_equal 0, code
    assert_includes log, 'HTTP 402 Payment Required: Monthly credit allowance exhausted.'
  end

  def test_429_with_fail_below_set_exits_1
    routes = { "/api/public/v1/apps/#{APP}/aso-score" => [429, { title: 'Too Many Requests' }] }
    code, log = run_step(routes, 'fail_below_score' => '50')
    assert_equal 1, code
    assert_includes log, 'HTTP 429 Too Many Requests'
    assert_includes log, 'fail_below_score is set'
  end

  def test_network_error_exits_0
    code, log = run_step(ok_routes, 'base_url' => 'http://127.0.0.1:1')
    assert_equal 0, code
    assert_includes log, '@@[error] ASOScan:'
  end

  def test_fail_below_score_above_actual_fails
    code, log = run_step(ok_routes, 'fail_below_score' => '70')
    assert_equal 1, code
    assert_includes log, 'score 64 is below fail_below_score 70'
  end

  def test_fail_below_score_under_actual_passes
    code, = run_step(ok_routes, 'fail_below_score' => '60')
    assert_equal 0, code
  end

  def test_invalid_fail_below_score_exits_1
    code, log = run_step(ok_routes, 'fail_below_score' => 'high')
    assert_equal 1, code
    assert_includes log, 'must be a whole number'
  end
end

Minitest.after_run do
  path = File.expand_path('../main.rb', __dir__)
  lines = Coverage.result[path] || []
  relevant = lines.compact
  pct = relevant.empty? ? 0 : 100.0 * relevant.count(&:positive?) / relevant.size
  puts format('main.rb line coverage: %.1f%%', pct)
end
