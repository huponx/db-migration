-- Preferences of a user (board colours, sounds, ...), kept on the server so every device signed in shows the same.
CREATE TABLE chess_user_settings (
    user_id    uuid PRIMARY KEY,
    data       jsonb NOT NULL DEFAULT '{}'::jsonb,
    updated_at timestamptz NOT NULL DEFAULT now()
);
