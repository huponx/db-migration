-- A login that asked for a code (OTP, captcha) and the session it gives once the user answers. The state of the challenge
-- (a token of the provider) and the session are sealed like the credentials; what the user is asked to type is not secret.
ALTER TABLE integration_connections
    ADD COLUMN challenge_sealed      bytea,
    ADD COLUMN challenge_step        int,
    ADD COLUMN challenge_inputs      jsonb       NOT NULL DEFAULT '[]',
    ADD COLUMN challenge_expires_at  timestamptz,
    ADD COLUMN challenge_attempts    int         NOT NULL DEFAULT 0,
    ADD COLUMN session_sealed        bytea,
    ADD COLUMN session_expires_at    timestamptz;
