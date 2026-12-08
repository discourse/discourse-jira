# frozen_string_literal: true

module DiscourseJira
  class InvalidApiResponse < ::StandardError
  end
  class InvalidURI < StandardError
  end

  class Api
    INVALID_RESPONSE = "Invalid response from Jira API server"

    def self.get_version!
      if SiteSetting.discourse_jira_api_version == 0
        data = JSON.parse(get("serverInfo").body)
        SiteSetting.discourse_jira_api_version = data["versionNumbers"][0]
      end

      SiteSetting.discourse_jira_api_version
    end

    def self.createmeta_restricted?
      api_version = get_version!
      api_version >= 9 && api_version < 1000
    end

    def self.jira_base_uri
      base = URI(SiteSetting.discourse_jira_url)
      unless %w[http https].include?(base.scheme) && base.host.present? && base.userinfo.nil? &&
               base.query.nil? && base.fragment.nil?
        raise InvalidURI
      end
      base.path = "#{base.path}/" unless base.path.end_with?("/")
      base
    rescue URI::Error, ArgumentError
      raise InvalidURI
    end

    def self.uri_for(base, endpoint)
      uri = URI.join(base.to_s, endpoint)
      unless [uri.scheme, uri.hostname, uri.port] == [base.scheme, base.hostname, base.port] &&
               uri.userinfo.nil? && uri.fragment.nil?
        raise InvalidURI
      end
      uri
    rescue URI::Error, ArgumentError
      raise InvalidURI
    end

    def self.perform_request(uri, request)
      valid = FinalDestination.new(uri.to_s).validate_uri
      unless valid
        # Admin-configured Jira servers may use a nonstandard service port.
        standard_port_uri = uri.dup
        standard_port_uri.port = uri.default_port
        valid =
          FinalDestination.new(uri.to_s, validate_uri: false).validate_uri &&
            FinalDestination.new(standard_port_uri.to_s).validate_uri
      end
      raise InvalidURI unless valid

      FinalDestination::HTTP.start(
        uri.host,
        uri.port,
        use_ssl: uri.scheme == "https",
        open_timeout: 10,
        read_timeout: 30,
        write_timeout: 30,
        total_timeout: 30,
        max_retries: 0,
      ) { |http| http.request(request) }
    rescue FinalDestination::SSRFDetector::DisallowedIpError => e
      Discourse.warn_exception(e, message: "SSRF detected", env: { url: uri.to_s })
      raise InvalidURI
    rescue SocketError, Timeout::Error
      raise InvalidURI
    end

    def self.make_request(endpoint)
      unless endpoint.start_with?("http://", "https://", "rest/api/2/")
        endpoint = "rest/api/2/#{endpoint}"
      end
      base = jira_base_uri
      uri = uri_for(base, endpoint)
      oauth2 = SiteSetting.discourse_jira_authentication_method == "oauth2_client_credentials"
      if oauth2
        if base.scheme != "https"
          raise InvalidApiResponse, I18n.t("discourse_jira.oauth2_https_required")
        end
        tokens = Oauth2Token.new(uri_for(base, "rest/oauth2/latest/token"))
        token = tokens.access_token
      end

      2.times do |attempt|
        authorization =
          if oauth2
            "Bearer #{token}"
          else
            "Basic " +
              Base64.strict_encode64(
                "#{SiteSetting.discourse_jira_username}:#{SiteSetting.discourse_jira_password}",
              )
          end
        headers = {
          "Content-Type" => "application/json",
          "Accept" => "application/json",
          "Authorization" => authorization,
        }
        response = perform_request(uri, yield(uri, headers))
        return response unless oauth2 && response.code == "401" && attempt.zero?

        token = tokens.access_token(rejected_token: token)
      end
    end

    def self.get(endpoint)
      make_request(endpoint) { |uri, headers| FinalDestination::HTTP::Get.new(uri, headers) }
    end

    def self.getJSON(endpoint)
      response = get(endpoint)

      if response.code != "200"
        invalid_response_exception(response, message: INVALID_RESPONSE, env: { endpoint: endpoint })
        return { error: INVALID_RESPONSE }
      end

      JSON.parse(response.body, symbolize_names: true)
    end

    def self.post(endpoint, body)
      make_request(endpoint) do |uri, headers|
        request = FinalDestination::HTTP::Post.new(uri, headers)
        request.body = body.to_json

        request
      end
    end

    def self.invalid_response_exception(response, message: INVALID_RESPONSE, env: {})
      e = InvalidApiResponse.new(response.body.presence || "")
      e.set_backtrace(caller)
      Discourse.warn_exception(e, message:, env: env)
      InvalidApiResponse.new(message)
    end
  end
end
