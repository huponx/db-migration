-- Chess, kid profiles shared with co-guardians. The profile stays one set of data keyed by its owner and profile id (there is
-- no copy per guardian); a guardian is a second adult of the same family workspace who may switch into the profile with
-- their OWN parent PIN. The share is valid only while both people are members of the workspace: the service checks it on
-- use and a job reconciles it. Same rules as before: user ids are plain uuids of identity, no foreign key leaves the
-- database, EraseMyData removes every row of the user.

CREATE TABLE chess_profile_guardians (
    profile_id   uuid        NOT NULL REFERENCES chess_profiles (id) ON DELETE CASCADE,
    user_id      uuid        NOT NULL,
    -- the family workspace the share lives in: it ends with the membership of either person
    workspace_id uuid        NOT NULL,
    added_by     uuid        NOT NULL,
    added_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (profile_id, user_id)
);
CREATE INDEX chess_profile_guardians_user ON chess_profile_guardians (user_id);
CREATE INDEX chess_profile_guardians_workspace ON chess_profile_guardians (workspace_id);

-- Nobody becomes a guardian without consent: an invite is accepted (or declined) by the person invited, within 7 days.
CREATE TABLE chess_profile_invites (
    id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    profile_id   uuid        NOT NULL REFERENCES chess_profiles (id) ON DELETE CASCADE,
    from_user    uuid        NOT NULL,
    to_user      uuid        NOT NULL,
    workspace_id uuid        NOT NULL,
    status       text        NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
    expires_at   timestamptz NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now(),
    decided_at   timestamptz
);
CREATE UNIQUE INDEX chess_profile_invites_pending ON chess_profile_invites (profile_id, to_user) WHERE status = 'pending';
CREATE INDEX chess_profile_invites_to ON chess_profile_invites (to_user) WHERE status = 'pending';
CREATE INDEX chess_profile_invites_from ON chess_profile_invites (from_user) WHERE status = 'pending';
