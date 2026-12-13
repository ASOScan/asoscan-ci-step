# ASOScan release step: prints the app's ASO score and its open ASO recommendations
# in the build log. Read-only. Stdlib only, so it runs on any CI image with Ruby.
require 'json'
require 'net/http'
require 'uri'

module AsoscanStep
  PRIORITY_ORDER = %w[critical high medium low].freeze

  module_function

  # Bitrise passes inputs by their step.yml key (api_key), Appcircle by its
  # component.yaml key (AC_ASOSCAN_API_KEY), Codemagic by the secret group name
  # (ASOSCAN_API_KEY). Read all three spellings.
  def input(env, name)
    [name, "AC_ASOSCAN_#{name.upcase}", "ASOSCAN_#{name.upcase}"]
      .map { |k| env[k].to_s.strip }
      .find { |v| !v.empty? }
  end

  def run(env = ENV, out = $stdout)
    api_key = input(env, 'api_key')
    app_id = input(env, 'app_id')
    country = input(env, 'country')
    base_url = (input(env, 'base_url') || 'https://asoscan.com').chomp('/')
    fail_below = input(env, 'fail_below_score')

    missing = { 'api_key' => api_key, 'app_id' => app_id }.select { |_, v| v.nil? }.keys
    unless missing.empty?
      out.puts "@@[error] ASOScan: missing required input #{missing.join(', ')}."
      return 1
    end
    if fail_below && fail_below !~ /\A\d+\z/
      out.puts "@@[error] ASOScan: fail_below_score must be a whole number, got #{fail_below.inspect}."
      return 1
    end
    fail_below = fail_below&.to_i

    query = country ? "?country=#{URI.encode_www_form_component(country)}" : ''
    app_path = "/api/public/v1/apps/#{URI.encode_www_form_component(app_id)}"
    begin
      score = get_json("#{base_url}#{app_path}/aso-score#{query}", api_key)
      recs = get_json("#{base_url}#{app_path}/recommendations#{query}", api_key)
    rescue StandardError => e # ApiError, network errors and bad JSON alike
      out.puts "@@[error] ASOScan: #{e.message}"
      out.puts(fail_below ? 'fail_below_score is set, so the step fails.' : 'The release continues.')
      return fail_below ? 1 : 0
    end

    open_recs = Array(recs['items'])
                .select { |r| r['status'] == 'open' }
                .sort_by { |r| PRIORITY_ORDER.index(r['priority']) || PRIORITY_ORDER.size }
    print_report(out, score, open_recs, "#{base_url}/apps/#{app_id}/metadata/recommendations")
    export(env, out, 'ASOSCAN_SCORE' => score['overall'].to_s,
                     'ASOSCAN_OPEN_RECOMMENDATIONS' => open_recs.size.to_s)

    if fail_below && score['overall'].to_i < fail_below
      out.puts "@@[error] ASOScan: score #{score['overall']} is below fail_below_score #{fail_below}."
      return 1
    end
    0
  end

  class ApiError < StandardError; end

  def get_json(url, api_key)
    uri = URI(url)
    req = Net::HTTP::Get.new(uri)
    req['Authorization'] = "Bearer #{api_key}"
    req['Accept'] = 'application/json'
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https',
                                              open_timeout: 15, read_timeout: 60) { |h| h.request(req) }
    return JSON.parse(res.body) if res.is_a?(Net::HTTPSuccess)

    problem = begin
      JSON.parse(res.body.to_s)
    rescue JSON::ParserError
      {}
    end
    problem = {} unless problem.is_a?(Hash)
    text = [problem['title'], problem['detail']].compact.join(': ')
    raise ApiError, "HTTP #{res.code} #{text.empty? ? res.message : text}"
  end

  def print_report(out, s, recs, link)
    out.puts "ASOScan ASO score (#{s['platform']}): #{s['overall']}/100, grade #{s['grade']}"
    out.puts "  Metadata    #{s['metadata']}/25"
    out.puts "  Ratings     #{s['ratings']}/25"
    out.puts "  Conversion  #{s['conversion']}/25#{' (proxy)' if s['conversionIsProxy']}"
    out.puts 'The score measures listing coverage (each field present and a sensible length), not copy quality.'
    out.puts ''
    out.puts "Open ASO recommendations: #{recs.size}"
    recs.each do |r|
      why = r['why'].to_s.gsub(/\s+/, ' ').strip
      why = "#{why[0, 157]}..." if why.size > 160
      out.puts "  [#{r['priority']}] #{r['title']}"
      out.puts "      #{why}" unless why.empty?
    end
    out.puts ''
    out.puts "See them in ASOScan: #{link}"
  end

  def export(env, out, values)
    envman = env['PATH'].to_s.split(File::PATH_SEPARATOR)
                        .map { |d| File.join(d, 'envman') }
                        .find { |f| File.executable?(f) && !File.directory?(f) }
    values.each do |k, v|
      if envman
        system(envman, 'add', '--key', k, '--value', v)
      elsif (file = env['AC_ENV_FILE_PATH'] || env['CM_ENV'])
        File.open(file, 'a') { |f| f.puts "#{k}=#{v}" }
      end
    end
    out.puts "Exported #{values.keys.join(', ')}." if envman || env['AC_ENV_FILE_PATH'] || env['CM_ENV']
  end
end

exit AsoscanStep.run if $PROGRAM_NAME == __FILE__
