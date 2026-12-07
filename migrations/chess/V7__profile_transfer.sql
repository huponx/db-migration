-- A kid profile can pass to another adult account (the other parent): the owner makes a one-time code (PIN required), the
-- other account redeems it and from then on owns the profile and what it learned. The code is stored as a hash only.
CREATE TABLE chess_profile_transfers (
    code_hash  text        PRIMARY KEY,
    profile_id uuid        NOT NULL REFERENCES chess_profiles (id) ON DELETE CASCADE,
    from_user  uuid        NOT NULL,
    expires_at timestamptz NOT NULL,
    used_at    timestamptz,
    used_by    uuid,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX chess_profile_transfers_profile ON chess_profile_transfers (profile_id);
