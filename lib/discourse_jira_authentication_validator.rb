# frozen_string_literal: true

class DiscourseJiraAuthenticationValidator
  def initialize(opts = {})
  end

  def valid_value?(value)
    value != "oauth2_client_credentials" ||
      (
        SiteSetting.discourse_jira_oauth2_client_id.present? &&
          SiteSetting.discourse_jira_oauth2_client_secret.present?
      )
  end

  def error_message
    I18n.t("discourse_jira.oauth2_configuration_error")
  end
end
