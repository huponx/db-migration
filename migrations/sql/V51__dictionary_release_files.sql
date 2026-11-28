-- Images and audio files of the cards (V21, V23): released = true says the size of the file is already taken off
-- the counters of dictionary_user_stats because no word uses it any more (the user deleted the word). The row and
-- the file stay until the cleanup of dictionary-worker deletes them (it takes off the size only of a row that is
-- not released). A word that uses the file again makes it count again.
ALTER TABLE dictionary_images ADD COLUMN released boolean NOT NULL DEFAULT false;
ALTER TABLE dictionary_audio  ADD COLUMN released boolean NOT NULL DEFAULT false;
