-- Chess, the import of the puzzle set from a file: an import may name an address (http or https) that chess-worker downloads the file
-- from, instead of the administrator uploading it. Empty for an upload. While the file is downloaded the import is `splitting` (the
-- worker that holds it renews its lease), then the file is cut like an uploaded one.
ALTER TABLE chess_puzzle_imports ADD COLUMN source_url text NOT NULL DEFAULT '';
