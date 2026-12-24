-- Moves the Poppy data back to the tables webchat-manager used, for going back
-- to the release before poppy-manager. Read README.md, "Poppy manager
-- (existing installs)", first: poppy-manager has to be removed before this runs,
-- and it must not run after restoring a backup made before the upgrade.
-- Run it from this file with the mysql client reading standard input, so that it
-- stops at the first error and commits nothing. It changes nothing unless the
-- data import marker exists, and a second run changes nothing.
-- Source: bin-poppy-manager/docs/operations.md (monorepo commit 6eaf9be10).

START TRANSACTION;

-- the guard: the statements below change nothing unless this run removed the marker
DELETE FROM poppy_data_imports WHERE name = 'webchat';
SET @n := ROW_COUNT();

DELETE FROM webchat_poppies WHERE @n = 1;
INSERT INTO webchat_poppies (id, customer_id, name, slug, status, organization_name, agent_description, domains, session_flow_id, message_flow_id, domain_status, tm_domain_check, blocked_client_ids, tm_create, tm_update, tm_delete, sign_in_enabled, sign_in_source_number, sign_in_scopes, sign_in_daily_send_limit)
  SELECT id, customer_id, name, slug, status, organization_name, agent_description, domains, session_flow_id, message_flow_id, domain_status, tm_domain_check, blocked_client_ids, tm_create, tm_update, tm_delete, sign_in_enabled, sign_in_source_number, sign_in_scopes, sign_in_daily_send_limit
  FROM poppy_poppies WHERE @n = 1;
DELETE FROM poppy_poppies WHERE @n = 1;

DELETE FROM webchat_poppy_keys WHERE @n = 1;
INSERT INTO webchat_poppy_keys (id, poppy_id, kid, public_jwk, private_key_ciphertext, encryption_key_version, tm_create)
  SELECT id, poppy_id, kid, public_jwk, private_key_ciphertext, encryption_key_version, tm_create
  FROM poppy_keys WHERE @n = 1;
DELETE FROM poppy_keys WHERE @n = 1;

DELETE FROM webchat_poppy_grants WHERE @n = 1;
INSERT INTO webchat_poppy_grants (id, customer_id, poppy_id, client_id, phone_number, scopes, tm_create, tm_update, tm_expire, tm_revoke)
  SELECT id, customer_id, poppy_id, client_id, phone_number, scopes, tm_create, tm_update, tm_expire, tm_revoke
  FROM poppy_grants WHERE @n = 1;
DELETE FROM poppy_grants WHERE @n = 1;

DELETE FROM webchat_poppy_authorization_codes WHERE @n = 1;
INSERT INTO webchat_poppy_authorization_codes (code_hash, grant_id, redirect_uri, code_challenge, tm_create, tm_expire, tm_used)
  SELECT code_hash, grant_id, redirect_uri, code_challenge, tm_create, tm_expire, tm_used
  FROM poppy_authorization_codes WHERE @n = 1;
DELETE FROM poppy_authorization_codes WHERE @n = 1;

DELETE FROM webchat_poppy_device_codes WHERE @n = 1;
INSERT INTO webchat_poppy_device_codes (device_code_hash, poppy_id, user_code_hash, client_id, scopes, status, grant_id, tm_last_poll, tm_create, tm_expire)
  SELECT device_code_hash, poppy_id, user_code_hash, client_id, scopes, status, grant_id, tm_last_poll, tm_create, tm_expire
  FROM poppy_device_codes WHERE @n = 1;
DELETE FROM poppy_device_codes WHERE @n = 1;

DELETE FROM webchat_poppy_refresh_tokens WHERE @n = 1;
INSERT INTO webchat_poppy_refresh_tokens (token_hash, grant_id, tm_create, tm_expire, tm_used, successor_seed)
  SELECT token_hash, grant_id, tm_create, tm_expire, tm_used, successor_seed
  FROM poppy_refresh_tokens WHERE @n = 1;
DELETE FROM poppy_refresh_tokens WHERE @n = 1;

COMMIT;
