# Discourse Jira plugin

## Features

- Jira projects, issue types, fields and field options will be synced automatically.
- Create a new Jira issue for a Discourse post with the dynamic issue creation form.
- Attach an existing Jira issue to a Discourse post.
- Sync the status of Jira issue using the webhooks.

## Configuration

Set the values for site settings below before enabling the plugin.

- discourse_jira_url: Put the URL of your Jira instance. It should end with `/` symbol.
- discourse_jira_authentication_method: Defaults to `basic`. Choose `oauth2_client_credentials` for a native Jira Data Center service account.
- discourse_jira_username: The username for Basic authentication (email address for Jira Cloud).
- discourse_jira_password: The password or API token for Basic authentication. Jira Cloud requires an API token.
- discourse_jira_enabled: Enable the Jira plugin for Discourse.
- discourse_jira_allowed_groups: Select the groups you want to allow to use this plugin (defaults to Admins).

### Jira Data Center service accounts

This branch supports the OAuth 2.0 client-credentials flow for a shared native
Jira Data Center service account. It does not provide per-user authorization or
Jira Cloud OAuth. Existing installations keep using Basic authentication until
an administrator selects the OAuth mode.

1. In Jira administration, open **User management → Service accounts** and create
   a service account. Grant `WRITE` (which includes `READ`) and restrict it to the
   projects Discourse needs. Save its client ID and client secret.
2. In Discourse admin settings, set `discourse_jira_url` to the Jira URL reachable
   from the Discourse server, including any context path and a trailing `/`.
   OAuth 2.0 requires HTTPS. A private Jira hostname must be explicitly permitted
   in Discourse's `allowed_internal_hosts` setting. Certificate and hostname
   verification remain enabled for HTTPS connections.
3. Set `discourse_jira_oauth2_client_id` and
   `discourse_jira_oauth2_client_secret`. Leave `discourse_jira_oauth2_scope` as
   `WRITE` to create issues and remote links. `READ` only permits reading data.
4. Set `discourse_jira_authentication_method` to `oauth2_client_credentials`,
   then enable the plugin. Configure the webhook separately as described below.

The token endpoint is derived from the Jira URL:
`<jira-url>/rest/oauth2/latest/token`. The plugin requests tokens using
`grant_type=client_credentials` and uses Bearer authentication for API calls.
Tokens are shared across Discourse processes through the site cache, renewed
shortly before the expiry reported by Jira, and renewed once if an API request
returns HTTP 401. Other errors do not trigger retries of issue creation.
Credential, scope, or Jira URL changes stop reusing the previous cached token.
Requests do not follow redirects or send credentials to another origin.

Administrators do not need to replace access tokens manually. They must update
the client secret when the service account's credentials expire, are rotated,
or are revoked. Expired credentials cannot be renewed by the plugin. Token
errors give a generic diagnostic without logging the token endpoint's response
body or client secret, including when verbose logging is enabled.

All Jira actions use the shared service account. Access remains controlled by
Discourse's allowed groups and Jira's scopes and project restrictions. Native
service accounts cannot call Jira administrative endpoints; confirm the Jira
version supports the non-admin REST endpoints needed by the integration.
See Atlassian's [service account overview](https://confluence.atlassian.com/enterprise/service-accounts-overview-1627095923.html)
and [scope and permission documentation](https://confluence.atlassian.com/enterprise/how-service-accounts-work-in-data-center-1627556033.html).

For development, run the plugin's Ruby specs from a Discourse checkout with
`LOAD_PLUGINS=1 bin/rspec plugins/discourse-jira/spec --exclude-pattern 'plugins/discourse-jira/spec/system/**/*_spec.rb'`.
The OAuth specs stub Jira's HTTP boundary and cover caching, expiry, rotation,
reauthentication, validation, and request destinations. A live integration test
still requires a configured Jira service account.

If this nested checkout inherits a newer Discourse RuboCop configuration, use
the matching Discourse lint dependencies by running
`BUNDLE_GEMFILE="$PWD/Gemfile" bin/lint --fix <changed-files>` from the Discourse
root. The plugin's standalone lint dependencies may be older.

### Webhook

Set a secret token to verify the incoming webhooks from Jira.

- discourse_jira_webhook_token: This token must be passed in the 't' query parameter of the webhook. For example: https://discourse.example.com/jira/issues/webhook?t=supersecret

### Debugging

discourse_jira_verbose_log: Enable this setting to log the payloads of both the incoming webhooks and outgoing API requests.
