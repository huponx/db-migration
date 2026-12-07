-- Tournament module (chess/docs/tournaments.md).
--
-- * chess_tournaments.status becomes `phase` (8 phases, with paused) and gets the configuration of a tournament:
--   format, visibility, access, dates, capacity, scoring, tie-breaks, the match resolution policy and so on;
-- * chess_tournament_players gets a registration status (replacing `withdrawn`), a seed and the waitlist position;
-- * chess_tournament_pairings (the matches) get a status, an outcome kind, the points awarded and the flags that say
--   whether the opponent counts in the tie-breaks;
-- * new: organizers (co-organizers and arbiters) and the extra games of a match (playoffs, second leg).
-- An invitation is a registration with status `invited`, so there is no separate invites table.
--
-- Existing rows keep their meaning: registration -> registration_open, running -> in_progress, finished -> completed.

-- ---- tournaments -------------------------------------------------------------------------------------------------------
ALTER TABLE chess_tournaments DROP CONSTRAINT IF EXISTS chess_tournaments_status_check;
ALTER TABLE chess_tournaments RENAME COLUMN status TO phase;
ALTER TABLE chess_tournaments ALTER COLUMN phase DROP DEFAULT;
UPDATE chess_tournaments SET phase = CASE phase
    WHEN 'registration' THEN 'registration_open'
    WHEN 'running'      THEN 'in_progress'
    WHEN 'finished'     THEN 'completed'
    ELSE phase END;
ALTER TABLE chess_tournaments ALTER COLUMN phase SET DEFAULT 'draft';
ALTER TABLE chess_tournaments ADD CONSTRAINT chess_tournaments_phase_check CHECK (phase IN
    ('draft', 'published', 'registration_open', 'registration_closed', 'in_progress', 'paused', 'completed', 'cancelled'));

DROP INDEX IF EXISTS chess_tournaments_open;
CREATE INDEX chess_tournaments_open ON chess_tournaments (starts_at)
    WHERE phase IN ('published', 'registration_open', 'registration_closed', 'in_progress', 'paused');

-- a round robin of 14 players has 13 rounds (26 with two legs); a knockout has at most 8
ALTER TABLE chess_tournaments DROP CONSTRAINT IF EXISTS chess_tournaments_rounds_check;
ALTER TABLE chess_tournaments ADD CONSTRAINT chess_tournaments_rounds_check CHECK (rounds BETWEEN 1 AND 63);

ALTER TABLE chess_tournaments
    ADD COLUMN description           text        NOT NULL DEFAULT '' CHECK (char_length(description) <= 4000),
    ADD COLUMN banner_url            text        NOT NULL DEFAULT '' CHECK (char_length(banner_url) <= 500),
    ADD COLUMN rules                 text        NOT NULL DEFAULT '' CHECK (char_length(rules) <= 8000),
    ADD COLUMN prizes                text        NOT NULL DEFAULT '' CHECK (char_length(prizes) <= 2000),
    ADD COLUMN format                text        NOT NULL DEFAULT 'swiss' CHECK (format IN ('swiss', 'round_robin', 'knockout')),
    ADD COLUMN legs                  integer     NOT NULL DEFAULT 1 CHECK (legs IN (1, 2)),
    ADD COLUMN allow_repeat          boolean     NOT NULL DEFAULT false,
    ADD COLUMN preset                text        NOT NULL DEFAULT 'custom' CHECK (preset IN ('custom', 'casual_swiss', 'rapid', 'round_robin', 'knockout')),
    ADD COLUMN visibility            text        NOT NULL DEFAULT 'public' CHECK (visibility IN ('public', 'unlisted', 'private')),
    ADD COLUMN access                text        NOT NULL DEFAULT 'everyone' CHECK (access IN ('everyone', 'workspace', 'invite_only')),
    ADD COLUMN min_rating            integer CHECK (min_rating IS NULL OR min_rating >= 0),
    ADD COLUMN max_rating            integer CHECK (max_rating IS NULL OR max_rating >= 0),
    ADD COLUMN allow_kids            boolean     NOT NULL DEFAULT true,
    ADD COLUMN min_players           integer     NOT NULL DEFAULT 2 CHECK (min_players >= 2),
    ADD COLUMN approval_required     boolean     NOT NULL DEFAULT false,
    ADD COLUMN waitlist_enabled      boolean     NOT NULL DEFAULT false,
    ADD COLUMN registration_opens_at timestamptz,
    ADD COLUMN registration_deadline timestamptz,
    ADD COLUMN ends_at               timestamptz,
    -- the points of each outcome and the kinds of bye (tournament.Scoring); {} means the defaults 1, 1/2, 0
    ADD COLUMN scoring               jsonb       NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN tiebreaks             text[]      NOT NULL DEFAULT ARRAY['buchholz'],
    -- the stages of a tied knockout match (tournament.Policy); {} means one game, then the higher seed advances
    ADD COLUMN match_resolution_policy jsonb     NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN seed_source           text        NOT NULL DEFAULT 'rating' CHECK (seed_source IN ('rating', 'registration_order', 'manual')),
    -- minutes a player has to start a game of a round (NULL: no deadline)
    ADD COLUMN round_deadline_minutes integer CHECK (round_deadline_minutes IS NULL OR round_deadline_minutes > 0),
    -- while paused: since when; the deadlines shift by this time on resuming
    ADD COLUMN paused_at             timestamptz,
    ADD COLUMN pause_reason          text        NOT NULL DEFAULT '',
    ADD COLUMN updated_at            timestamptz NOT NULL DEFAULT now(),
    ADD CONSTRAINT chess_tournaments_rating_range CHECK (min_rating IS NULL OR max_rating IS NULL OR min_rating <= max_rating),
    ADD CONSTRAINT chess_tournaments_min_max_players CHECK (min_players <= max_players);

-- ---- registrations -----------------------------------------------------------------------------------------------------
ALTER TABLE chess_tournament_players
    ADD COLUMN status            text    NOT NULL DEFAULT 'confirmed' CHECK (status IN
        ('invited', 'pending', 'confirmed', 'waitlisted', 'rejected', 'withdrawn', 'disqualified')),
    ADD COLUMN seed              integer,
    ADD COLUMN waitlist_position integer,
    ADD COLUMN approved_by       uuid,
    ADD COLUMN invited_by        uuid,
    ADD COLUMN note              text    NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    -- false for a player registered without a rating (they are seeded after the rated ones)
    ADD COLUMN rated             boolean NOT NULL DEFAULT true,
    ADD COLUMN decided_at        timestamptz;
UPDATE chess_tournament_players SET status = 'withdrawn' WHERE withdrawn;
ALTER TABLE chess_tournament_players DROP COLUMN withdrawn;
CREATE INDEX chess_tournament_players_status ON chess_tournament_players (tournament_id, status);

-- ---- organizers --------------------------------------------------------------------------------------------------------
-- The creator is the organizer (chess_tournaments.created_by). A co-organizer runs the tournament; an arbiter only
-- settles results and disputes.
CREATE TABLE chess_tournament_organizers (
    tournament_id uuid        NOT NULL REFERENCES chess_tournaments (id) ON DELETE CASCADE,
    user_id       uuid        NOT NULL,
    role          text        NOT NULL CHECK (role IN ('co_organizer', 'arbiter')),
    added_by      uuid        NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tournament_id, user_id)
);
CREATE INDEX chess_tournament_organizers_user ON chess_tournament_organizers (user_id);

-- ---- matches -----------------------------------------------------------------------------------------------------------
ALTER TABLE chess_tournament_pairings
    ADD COLUMN status           text          NOT NULL DEFAULT 'scheduled' CHECK (status IN
        ('scheduled', 'ready', 'in_progress', 'completed', 'aborted', 'forfeit', 'disputed')),
    ADD COLUMN outcome_kind     text CHECK (outcome_kind IN ('played', 'admin', 'forfeit_white', 'forfeit_black', 'double_forfeit', 'bye', 'aborted')),
    ADD COLUMN bye_type         text CHECK (bye_type IN ('requested', 'pairing_bye', 'full_point_bye', 'half_point_bye', 'zero_point_bye')),
    ADD COLUMN forfeit_reason   text CHECK (forfeit_reason IN ('no_show', 'opponent_withdrew', 'disqualified', 'timeout_before_start', 'arbiter_decision')),
    ADD COLUMN score_white      numeric(5, 2),
    ADD COLUMN score_black      numeric(5, 2),
    ADD COLUMN counts_for_white boolean       NOT NULL DEFAULT true,
    ADD COLUMN counts_for_black boolean       NOT NULL DEFAULT true,
    ADD COLUMN starts_at        timestamptz,
    ADD COLUMN deadline_at      timestamptz,
    ADD COLUMN dispute_reason   text          NOT NULL DEFAULT '',
    ADD COLUMN disputed_by      uuid,
    ADD COLUMN decided_by       uuid,
    ADD COLUMN decided_at       timestamptz,
    -- the result of the game at game_id (the match result of a knockout is who goes on, so it can differ)
    ADD COLUMN game_result      text,
    -- how many games this board has had: a game that was replaced (a result changed upstream) gets a new request id
    ADD COLUMN game_gen         integer       NOT NULL DEFAULT 0;

-- results that were stored before: 1-0, 0-1, 1/2-1/2, 'bye', and 0-0 for a game that was aborted
UPDATE chess_tournament_pairings SET
    game_result  = CASE WHEN result IN ('1-0', '0-1', '1/2-1/2') THEN result END,
    status       = CASE WHEN result IS NULL THEN CASE WHEN game_id IS NULL THEN 'scheduled' ELSE 'in_progress' END
                        WHEN result = '0-0' THEN 'aborted' ELSE 'completed' END,
    outcome_kind = CASE WHEN result IS NULL THEN NULL WHEN result = 'bye' THEN 'bye' WHEN result = '0-0' THEN 'aborted' ELSE 'played' END,
    bye_type     = CASE WHEN result = 'bye' THEN 'pairing_bye' END,
    score_white  = CASE result WHEN '1-0' THEN 1 WHEN '0-1' THEN 0 WHEN '1/2-1/2' THEN 0.5 WHEN 'bye' THEN 1 WHEN '0-0' THEN 0 END,
    score_black  = CASE result WHEN '1-0' THEN 0 WHEN '0-1' THEN 1 WHEN '1/2-1/2' THEN 0.5 WHEN 'bye' THEN 0 WHEN '0-0' THEN 0 END,
    counts_for_white = coalesce(result NOT IN ('bye', '0-0'), true),
    counts_for_black = coalesce(result NOT IN ('bye', '0-0'), true)
WHERE true;
CREATE INDEX chess_tournament_pairings_open ON chess_tournament_pairings (tournament_id, round) WHERE status NOT IN ('completed', 'aborted', 'forfeit');

-- The further games of a match: the second leg of a round robin, the playoff games and the armageddon of a knockout match.
-- The first game of a match stays in chess_tournament_pairings.game_id.
CREATE TABLE chess_tournament_match_games (
    tournament_id uuid    NOT NULL,
    round         integer NOT NULL,
    board         integer NOT NULL,
    seq           integer NOT NULL CHECK (seq >= 2),
    -- the index of the stage in the match resolution policy
    stage_index   integer NOT NULL DEFAULT 0,
    stage         text    NOT NULL CHECK (stage IN ('regular', 'rapid_playoff', 'blitz_playoff', 'armageddon')),
    white_id      uuid,
    black_id      uuid,
    game_id       uuid    REFERENCES chess_games (id) ON DELETE SET NULL,
    result        text,
    PRIMARY KEY (tournament_id, round, board, seq),
    FOREIGN KEY (tournament_id, round, board) REFERENCES chess_tournament_pairings (tournament_id, round, board) ON DELETE CASCADE
);
CREATE INDEX chess_tournament_match_games_game ON chess_tournament_match_games (game_id) WHERE game_id IS NOT NULL;
