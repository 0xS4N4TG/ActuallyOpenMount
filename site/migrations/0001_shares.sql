-- One row per share link that uses the expiry service.
-- half is half of the share key (the other half is in the link); it is
-- useless without that half and the encrypted copy in the sharer's Drive.
CREATE TABLE shares (
  id          TEXT    NOT NULL PRIMARY KEY, -- 32 hex chars, the share's random id
  half        TEXT    NOT NULL,             -- base64url of 32 bytes (B = K xor A)
  expires     INTEGER NOT NULL,             -- unix seconds
  revoke_hash TEXT    NOT NULL              -- hex SHA-256 of the 32-byte revoke token
) WITHOUT ROWID;

CREATE INDEX shares_expires ON shares (expires);
