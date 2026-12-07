# 使い方: bundle exec ruby fastlane/scripts/start_build.rb [ブランチ名（既定 main）] [--dry-run]
# Xcode Cloud の「Default」ワークフローでビルドを開始する（アーカイブ → TestFlight 内部テスト。SPEC-REVIEW J6）。
# 開始するのはユーザーに頼まれたときだけ（CLAUDE.md、SPEC-REVIEW T3）。
# --dry-run を付けると、開始するワークフローとブランチを表示するだけで開始しない。
# fastlane に Xcode Cloud のアクションはないので App Store Connect API（ciBuildRuns）を直接呼ぶ。
# API キーは Fastfile と同じもの（SPEC-REVIEW J3）。
require 'spaceship'; require 'json'; require 'net/http'
j = JSON.parse(File.read(ENV["AGNORIA_ASC_API_KEY_JSON"] || File.expand_path("~/git/runrun-ios/fastlane/api_key.json")))
TOK = Spaceship::ConnectAPI::Token.create(key_id: j['key_id'], issuer_id: j['issuer_id'], key: j['key']).text
BASE = "https://api.appstoreconnect.apple.com/v1/"
def call(method, path, body = nil)
  uri = URI(BASE + path)
  req = { 'GET' => Net::HTTP::Get, 'POST' => Net::HTTP::Post }[method].new(uri)
  req['Authorization'] = "Bearer #{TOK}"; req['Content-Type'] = 'application/json'
  req.body = JSON.generate(body) if body
  res = Net::HTTP.start(uri.host, 443, use_ssl: true) { |h| h.request(req) }
  data = res.body.to_s.empty? ? {} : JSON.parse(res.body)
  raise "#{method} #{path} -> #{res.code}: #{data['errors'].inspect}" unless res.code.start_with?('2')
  data
end

dry_run = !ARGV.delete("--dry-run").nil?
branch = ARGV[0] || "main"

app = call('GET', "apps?filter[bundleId]=com.himatsubu.Agnoria")['data'].first or abort "App が見つかりません"
product = call('GET', "apps/#{app['id']}/ciProduct")['data']
workflow = call('GET', "ciProducts/#{product['id']}/workflows")['data'].find { |w| w['attributes']['name'] == "Default" } or abort "Default ワークフローが見つかりません"
abort "Default ワークフローが無効になっています" unless workflow['attributes']['isEnabled']
repo = call('GET', "ciWorkflows/#{workflow['id']}/repository")['data']
ref = call('GET', "scmRepositories/#{repo['id']}/gitReferences?limit=200")['data'].find { |r|
  a = r['attributes']; a['kind'] == "BRANCH" && a['name'] == branch && !a['isDeleted']
} or abort "ブランチ #{branch} が見つかりません"

target = "#{repo['attributes']['ownerName']}/#{repo['attributes']['repositoryName']} の #{branch}（ワークフロー: Default）"
if dry_run
  puts "開始しません（--dry-run）: #{target}"
  exit
end

run = call('POST', "ciBuildRuns", { data: { type: "ciBuildRuns", attributes: {}, relationships: {
  workflow: { data: { type: "ciWorkflows", id: workflow['id'] } },
  sourceBranchOrTag: { data: { type: "scmGitReferences", id: ref['id'] } } } } })['data']
puts "ビルド #{run['attributes']['number']} を開始しました: #{target}"
puts "id: #{run['id']}"
