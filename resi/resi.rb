require "json"
require "net/http"
require "fileutils"

module Resi
    extend self

    BASE = "https://central.resi.io"
    TOKEN_FILE = File.expand_path("~/.config/resi/token.json")

    def login(username, password)
        res = request(Net::HTTP::Post, "/api/v3/auth/token", body: { username: username, password: password, grant_type: "password_cookie" })
        FileUtils.mkdir_p(File.dirname(TOKEN_FILE), mode: 0o700)
        File.write(TOKEN_FILE, JSON.generate(token: res["access_token"], expires_at: Time.now.to_i + res["expires_in"].to_i), perm: 0o600)
        Time.at(Time.now.to_i + res["expires_in"].to_i)
    end

    def token
        abort "No Resi token: run ./resi-login yourself first" unless File.exist?(TOKEN_FILE)
        saved = JSON.parse(File.read(TOKEN_FILE))
        abort "The Resi token expired at #{Time.at(saved["expires_at"])}: run ./resi-login again" if Time.now.to_i >= saved["expires_at"]
        saved["token"]
    end

    def get(path)
        request(Net::HTTP::Get, path, token: token)
    end

    def encoders
        cid = get("/api_v2.svc/users/me")["customerId"]
        names = get("/api_v2.svc/encoders?wide=true").to_h { |e| [e["uuid"], e["name"]] }
        get("/api/v3/customers/#{cid}/encoders/status?wide=true").map { |s| s.merge("name" => names[s["uuid"]]) }
    end

    private

    def request(klass, path, token: nil, body: nil)
        uri = URI(BASE + path)
        req = klass.new(uri)
        req["Authorization"] = "X-Bearer #{token}" if token
        if body
            req["Content-Type"] = "application/json"
            req.body = JSON.generate(body)
        end
        res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
        abort "Resi #{klass::METHOD} #{path} answered #{res.code}" unless res.is_a?(Net::HTTPSuccess)
        JSON.parse(res.body)
    end
end
