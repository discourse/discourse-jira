# frozen_string_literal: true

module DiscourseJira
  class Oauth2Token
    def initialize(token_uri)
      @client_id = SiteSetting.discourse_jira_oauth2_client_id
      @client_secret = SiteSetting.discourse_jira_oauth2_client_secret
      @scope = SiteSetting.discourse_jira_oauth2_scope
      @uri = token_uri
      @cache_key =
        "discourse_jira_oauth2_#{Digest::SHA256.hexdigest([@uri.to_s, @client_id, @client_secret, @scope].to_json)}"
    end

    def access_token(rejected_token: nil)
      if @client_id.blank? || @client_secret.blank?
        raise InvalidApiResponse, I18n.t("discourse_jira.oauth2_configuration_error")
      end

      DistributedMutex.synchronize(@cache_key, validity: 60) do
        cached = Discourse.cache.read(@cache_key)
        if cached && cached[:expires_at] > Time.now.to_f && cached[:token] != rejected_token
          return cached[:token]
        end

        Discourse.cache.delete(@cache_key)
        request = FinalDestination::HTTP::Post.new(@uri, "Accept" => "application/json")
        request.set_form_data(
          grant_type: "client_credentials",
          client_id: @client_id,
          client_secret: @client_secret,
          scope: @scope,
        )
        requested_at = Time.now.to_f
        response = Api.perform_request(@uri, request)
        if response.code != "200"
          raise InvalidApiResponse, I18n.t("discourse_jira.oauth2_token_error")
        end

        data = JSON.parse(response.body)
        token = data.is_a?(Hash) && data["access_token"]
        lifetime = data.is_a?(Hash) && data["expires_in"]
        unless token.is_a?(String) && token.match?(%r{\A[A-Za-z0-9\-._~+/=]+\z}) &&
                 data["token_type"].to_s.casecmp?("Bearer") &&
                 lifetime.to_s.match?(/\A[1-9][0-9]*\z/)
          raise InvalidApiResponse, I18n.t("discourse_jira.oauth2_token_error")
        end

        lifetime = lifetime.to_i
        if requested_at + lifetime <= Time.now.to_f
          raise InvalidApiResponse, I18n.t("discourse_jira.oauth2_token_error")
        end
        expires_at = requested_at + lifetime - [60, (lifetime / 10.0).ceil].min
        remaining = expires_at - Time.now.to_f
        if remaining.positive?
          Discourse.cache.write(
            @cache_key,
            { token: token, expires_at: expires_at },
            expires_in: remaining.ceil,
          )
        end
        token
      end
    rescue JSON::ParserError
      raise InvalidApiResponse, I18n.t("discourse_jira.oauth2_token_error"), cause: nil
    end
  end
end
