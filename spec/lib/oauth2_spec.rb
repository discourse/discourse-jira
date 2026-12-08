# frozen_string_literal: true

RSpec.describe DiscourseJira::Api do
  let(:token_url) { "https://jira.example.com/rest/oauth2/latest/token" }
  let(:issue_url) { "https://jira.example.com/rest/api/2/issue/TEST-123" }
  let(:token_response) { { access_token: "first-token", token_type: "Bearer", expires_in: 3600 } }
  let(:token_request) do
    stub_request(:post, token_url).with(
      body: {
        grant_type: "client_credentials",
        client_id: "client-id",
        client_secret: "client-secret",
        scope: "WRITE",
      },
      headers: {
        "Content-Type" => "application/x-www-form-urlencoded",
      },
    )
  end

  before do
    SiteSetting.discourse_jira_enabled = true
    SiteSetting.discourse_jira_url = "https://jira.example.com/"
    SiteSetting.discourse_jira_oauth2_client_id = "client-id"
    SiteSetting.discourse_jira_oauth2_client_secret = "client-secret"
    SiteSetting.discourse_jira_authentication_method = "oauth2_client_credentials"
  end

  describe ".get with OAuth 2.0" do
    it "requests a token and reuses it for subsequent requests" do
      token_request.to_return(status: 200, body: token_response.to_json)
      issue_request =
        stub_request(:get, issue_url).with(
          headers: {
            "Authorization" => "Bearer first-token",
          },
        ).to_return(status: 200, body: { key: "TEST-123" }.to_json)

      2.times { expect(described_class.get("issue/TEST-123").code).to eq("200") }

      expect(token_request).to have_been_requested.once
      expect(issue_request).to have_been_requested.twice
    end

    it "renews the token before its expiry" do
      freeze_time
      token_request
        .to_return(status: 200, body: token_response.to_json)
        .then
        .to_return(status: 200, body: token_response.merge(access_token: "second-token").to_json)
      stub_request(:get, issue_url).with(
        headers: {
          "Authorization" => "Bearer first-token",
        },
      ).to_return(status: 200)
      renewed_request =
        stub_request(:get, issue_url).with(
          headers: {
            "Authorization" => "Bearer second-token",
          },
        ).to_return(status: 200)

      described_class.get("issue/TEST-123")
      freeze_time 3541.seconds.from_now
      described_class.get("issue/TEST-123")

      expect(token_request).to have_been_requested.twice
      expect(renewed_request).to have_been_requested.once
    end

    it "uses a new token immediately after credentials or scope change" do
      token_request.to_return(status: 200, body: token_response.to_json)
      stub_request(:get, issue_url).to_return(status: 200)
      described_class.get("issue/TEST-123")

      SiteSetting.discourse_jira_oauth2_client_secret = "rotated-secret"
      SiteSetting.discourse_jira_oauth2_scope = "READ"
      rotated_request =
        stub_request(:post, token_url).with(
          body: {
            grant_type: "client_credentials",
            client_id: "client-id",
            client_secret: "rotated-secret",
            scope: "READ",
          },
        ).to_return(status: 200, body: token_response.merge(access_token: "rotated-token").to_json)
      described_class.get("issue/TEST-123")

      expect(rotated_request).to have_been_requested.once
    end

    it "retries once with a new token after a 401" do
      token_request
        .to_return(status: 200, body: token_response.to_json)
        .then
        .to_return(status: 200, body: token_response.merge(access_token: "second-token").to_json)
      rejected_request =
        stub_request(:get, issue_url).with(
          headers: {
            "Authorization" => "Bearer first-token",
          },
        ).to_return(status: 401)
      renewed_request =
        stub_request(:get, issue_url).with(
          headers: {
            "Authorization" => "Bearer second-token",
          },
        ).to_return(status: 200)

      expect(described_class.get("issue/TEST-123").code).to eq("200")
      expect(rejected_request).to have_been_requested.once
      expect(renewed_request).to have_been_requested.once
      expect(token_request).to have_been_requested.twice
    end

    it "stops after a second 401" do
      token_request.to_return(status: 200, body: token_response.to_json)
      issue_request = stub_request(:get, issue_url).to_return(status: 401)

      expect(described_class.get("issue/TEST-123").code).to eq("401")
      expect(token_request).to have_been_requested.twice
      expect(issue_request).to have_been_requested.twice
    end

    it "returns a 403 without requesting another token" do
      token_request.to_return(status: 200, body: token_response.to_json)
      stub_request(:get, issue_url).to_return(status: 403)

      expect(described_class.get("issue/TEST-123").code).to eq("403")
      expect(token_request).to have_been_requested.once
    end

    it "reports token failures without exposing the response body" do
      secret = SiteSetting.discourse_jira_oauth2_client_secret
      token_request.to_return(status: 400, body: { error_description: secret }.to_json)

      expect { described_class.get("issue/TEST-123") }.to raise_error(
        DiscourseJira::InvalidApiResponse,
        I18n.t("discourse_jira.oauth2_token_error"),
      )
      expect(token_request).to have_been_requested.once
    end

    it "rejects malformed or incomplete token responses" do
      [
        "invalid json",
        "null",
        token_response.except(:access_token).to_json,
        token_response.merge(token_type: "Basic").to_json,
        token_response.merge(access_token: "invalid\r\ntoken").to_json,
        token_response.merge(expires_in: 0).to_json,
      ].each do |body|
        token_request.to_return(status: 200, body: body)
        expect { described_class.get("issue/TEST-123") }.to raise_error(
          DiscourseJira::InvalidApiResponse,
          I18n.t("discourse_jira.oauth2_token_error"),
        )
      end
    end

    it "reports missing credentials even if they are removed after enabling OAuth" do
      SiteSetting.discourse_jira_oauth2_client_secret = ""

      expect { described_class.get("issue/TEST-123") }.to raise_error(
        DiscourseJira::InvalidApiResponse,
        I18n.t("discourse_jira.oauth2_configuration_error"),
      )
    end

    it "refuses absolute API URLs on another origin before requesting a token" do
      expect {
        described_class.get("https://another-jira.example.com/rest/api/2/issue/TEST-123")
      }.to raise_error(DiscourseJira::InvalidURI)
      expect(a_request(:post, token_url)).not_to have_been_made
    end

    it "rejects an HTTP Jira URL before requesting a token or sending an API request" do
      SiteSetting.discourse_jira_url = "http://jira.example.com/"

      expect { described_class.get("issue/TEST-123") }.to raise_error(
        DiscourseJira::InvalidApiResponse,
        I18n.t("discourse_jira.oauth2_https_required"),
      )
    end

    it "uses the same Jira URL for the API request and token exchange if the setting changes" do
      SiteSetting.stubs(:discourse_jira_url).returns(
        "https://jira.example.com/",
        "https://other-jira.example.com/",
      )
      token_request.to_return(status: 200, body: token_response.to_json)
      stub_request(:get, issue_url).with(
        headers: {
          "Authorization" => "Bearer first-token",
        },
      ).to_return(status: 200)

      expect(described_class.get("issue/TEST-123").code).to eq("200")
      expect(token_request).to have_been_requested.once
    end

    it "keeps the Jira context path and configured service port" do
      SiteSetting.discourse_jira_url = "https://jira.example.com:8443/jira"
      context_token_request =
        stub_request(
          :post,
          "https://jira.example.com:8443/jira/rest/oauth2/latest/token",
        ).to_return(status: 200, body: token_response.to_json)
      stub_request(:get, "https://jira.example.com:8443/jira/rest/api/2/issue/TEST-123").with(
        headers: {
          "Authorization" => "Bearer first-token",
        },
      ).to_return(status: 200)

      expect(described_class.get("issue/TEST-123").code).to eq("200")
      expect(context_token_request).to have_been_requested.once
    end

    it "respects URL policies for nonstandard service ports" do
      SiteSetting.discourse_jira_url = "https://jira.example.com:8443/"

      FinalDestination.with_url_policy(->(uri) { uri.port == 443 }) do
        expect { described_class.get("issue/TEST-123") }.to raise_error(DiscourseJira::InvalidURI)
      end
    end

    it "rejects a token endpoint redirect without forwarding credentials" do
      token_request.to_return(status: 302, headers: { "Location" => "https://login.example.com/" })

      expect { described_class.get("issue/TEST-123") }.to raise_error(
        DiscourseJira::InvalidApiResponse,
      )
      expect(a_request(:post, "https://login.example.com/")).not_to have_been_made
    end
  end

  describe ".post with OAuth 2.0" do
    it "preserves the issue body when retrying after a rejected token" do
      token_request
        .to_return(status: 200, body: token_response.to_json)
        .then
        .to_return(status: 200, body: token_response.merge(access_token: "second-token").to_json)
      body = { fields: { summary: "A new issue" } }
      stub_request(:post, issue_url).with(
        headers: {
          "Authorization" => "Bearer first-token",
        },
        body: body.to_json,
      ).to_return(status: 401)
      successful_request =
        stub_request(:post, issue_url).with(
          headers: {
            "Authorization" => "Bearer second-token",
          },
          body: body.to_json,
        ).to_return(status: 201)

      expect(described_class.post("issue/TEST-123", body).code).to eq("201")
      expect(successful_request).to have_been_requested.once
    end

    it "returns server failures without repeating issue creation" do
      token_request.to_return(status: 200, body: token_response.to_json)
      issue_request = stub_request(:post, issue_url).to_return(status: 500)

      expect(described_class.post("issue/TEST-123", {}).code).to eq("500")
      expect(issue_request).to have_been_requested.once
      expect(token_request).to have_been_requested.once
    end
  end
end
