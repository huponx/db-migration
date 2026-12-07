-- The badges of the progress page: a rule (a metric of the player and a target) with a name per language and an icon.
-- The administrator adds and retires them; the six first ones are what the code had before, and two new ones.
CREATE TABLE chess_badges (
    id         text        PRIMARY KEY CHECK (id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'),
    metric     text        NOT NULL,
    target     integer     NOT NULL CHECK (target >= 1),
    icon       text        NOT NULL DEFAULT 'award',
    position   integer     NOT NULL DEFAULT 0 CHECK (position >= 0),
    archived   boolean     NOT NULL DEFAULT false,
    -- {"vi": "...", "en": "..."}
    names      jsonb       NOT NULL,
    version    integer     NOT NULL DEFAULT 1,
    updated_by text,
    updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO chess_badges (id, metric, target, icon, position, names) VALUES
    ('first_win',   'wins',           1,   'trophy',   10, '{"vi": "Chiến thắng đầu tiên", "en": "First win"}'),
    ('games_10',    'games',          10,  'swords',   20, '{"vi": "Chơi 10 ván", "en": "10 games played"}'),
    ('win_streak_5','win_streak',     5,   'flame',    30, '{"vi": "Thắng 5 ván liên tiếp", "en": "5 wins in a row"}'),
    ('mate_win',    'checkmate_wins', 1,   'crown',    40, '{"vi": "Thắng bằng chiếu hết", "en": "Win by checkmate"}'),
    ('puzzles_100', 'puzzles_solved', 100, 'puzzle',   50, '{"vi": "Giải 100 câu đố", "en": "100 puzzles solved"}'),
    ('streak_7',    'day_streak',     7,   'zap',      60, '{"vi": "Chuỗi câu đố 7 ngày", "en": "7-day puzzle streak"}'),
    ('lessons_10',  'lessons',        10,  'book-open',70, '{"vi": "Hoàn thành 10 bài học", "en": "10 lessons finished"}'),
    ('rush_20',     'rush_best',      20,  'rocket',   80, '{"vi": "Rush đạt 20 điểm", "en": "Rush score of 20"}');
