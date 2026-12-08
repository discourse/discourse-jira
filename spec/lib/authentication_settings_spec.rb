# frozen_string_literal: true

RSpec.describe SiteSetting do
  it "requires client credentials before selecting OAuth 2.0" do
    expect(SiteSetting.discourse_jira_authentication_method).to eq("basic")
    expect do
      SiteSetting.discourse_jira_authentication_method = "oauth2_client_credentials"
    end.to raise_error(
      Discourse::InvalidParameters,
      "discourse_jira_authentication_method: #{I18n.t("discourse_jira.oauth2_configuration_error")}",
    )

    SiteSetting.discourse_jira_oauth2_client_id = "client-id"
    SiteSetting.discourse_jira_oauth2_client_secret = "client-secret"
    SiteSetting.discourse_jira_authentication_method = "oauth2_client_credentials"

    expect(SiteSetting.discourse_jira_authentication_method).to eq("oauth2_client_credentials")
  end
end
