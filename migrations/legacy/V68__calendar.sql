-- Calendar: the days off of each country, shared by every app that moves a date to a working day (finance for the
-- installments of a bank that does so). Nothing here knows the apps. The permissions are registered by the service
-- at its start; the member role only has to hold the one for reading (the apps ask on behalf of the user), and an
-- admin holding "*" has the others.
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('member', 'calendar:day:read')
ON CONFLICT DO NOTHING;

CREATE TABLE calendar_countries (
    country      char(2)     PRIMARY KEY CHECK (country = upper(country) AND country ~ '^[A-Z]{2}$'),
    name         text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 100),
    -- bit n is the weekday n (Sunday 0 ... Saturday 6): the default Saturday + Sunday is 65 (bits 0 and 6)
    weekend_days smallint    NOT NULL DEFAULT 65 CHECK (weekend_days BETWEEN 1 AND 127),
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now()
);

-- holiday: a day off that is not a weekly day off. workday: a working day although it is a weekly day off (a Saturday
-- worked to make up for a bridge day). A date without a row follows the weekly days off of its country.
CREATE TABLE calendar_days (
    id         uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    country    char(2)     NOT NULL REFERENCES calendar_countries (country) ON DELETE CASCADE,
    day        date        NOT NULL,
    kind       text        NOT NULL CHECK (kind IN ('holiday', 'workday')),
    name       text        NOT NULL DEFAULT '' CHECK (char_length(name) <= 200),
    created_by uuid        REFERENCES identity_users (id) ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (country, day)
);

INSERT INTO calendar_countries (country, name, weekend_days) VALUES
    ('VN', 'Vietnam', 65), ('US', 'United States', 65), ('GB', 'United Kingdom', 65), ('SG', 'Singapore', 65),
    ('JP', 'Japan', 65), ('AU', 'Australia', 65), ('SA', 'Saudi Arabia', 96)
ON CONFLICT DO NOTHING;
