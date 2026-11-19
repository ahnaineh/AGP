const applicationId = 0x41475052; // AGPR
const schemaVersion = 1;

const schema = '''
CREATE TABLE revisions (
  revision INTEGER PRIMARY KEY,
  change TEXT NOT NULL
);
CREATE TABLE meetings (
  id TEXT NOT NULL PRIMARY KEY,
  revision INTEGER NOT NULL REFERENCES revisions
);
CREATE TABLE recordings (
  id TEXT NOT NULL PRIMARY KEY,
  duration_ms INTEGER NOT NULL CHECK(duration_ms > 0)
);
CREATE TABLE membership_versions (
  recording_id TEXT NOT NULL REFERENCES recordings,
  revision INTEGER NOT NULL REFERENCES revisions,
  PRIMARY KEY(recording_id, revision)
);
CREATE TABLE membership_intervals (
  recording_id TEXT NOT NULL,
  revision INTEGER NOT NULL,
  meeting_id TEXT NOT NULL REFERENCES meetings,
  start_ms INTEGER NOT NULL CHECK(start_ms >= 0),
  end_ms INTEGER NOT NULL CHECK(end_ms > start_ms),
  FOREIGN KEY(recording_id, revision) REFERENCES membership_versions,
  PRIMARY KEY(recording_id, revision, meeting_id, start_ms)
);
CREATE INDEX membership_by_meeting ON membership_intervals(meeting_id, recording_id, revision);
CREATE VIEW current_membership AS
  SELECT m.* FROM membership_intervals m
  WHERE m.revision = (SELECT MAX(v.revision) FROM membership_versions v
    WHERE v.recording_id = m.recording_id);
CREATE TABLE tracks (
  recording_id TEXT NOT NULL REFERENCES recordings,
  track_id TEXT NOT NULL,
  label TEXT NOT NULL,
  created_revision INTEGER NOT NULL REFERENCES revisions,
  PRIMARY KEY(recording_id, track_id)
);
CREATE TABLE track_people (
  meeting_id TEXT NOT NULL REFERENCES meetings,
  recording_id TEXT NOT NULL,
  track_id TEXT NOT NULL,
  revision INTEGER NOT NULL REFERENCES revisions,
  person_id TEXT,
  FOREIGN KEY(recording_id, track_id) REFERENCES tracks,
  PRIMARY KEY(meeting_id, recording_id, track_id, revision)
);
CREATE TABLE segments (
  recording_id TEXT NOT NULL REFERENCES recordings,
  segment_id TEXT NOT NULL,
  revision INTEGER NOT NULL REFERENCES revisions,
  start_ms INTEGER NOT NULL CHECK(start_ms >= 0),
  end_ms INTEGER NOT NULL CHECK(end_ms > start_ms),
  text TEXT NOT NULL,
  track_id TEXT,
  FOREIGN KEY(recording_id, track_id) REFERENCES tracks,
  PRIMARY KEY(recording_id, segment_id, revision)
);
CREATE INDEX segments_by_track ON segments(recording_id, track_id);
CREATE VIEW current_segments AS
  SELECT s.* FROM segments s
  WHERE s.revision = (SELECT MAX(v.revision) FROM segments v
    WHERE v.recording_id = s.recording_id AND v.segment_id = s.segment_id);
CREATE TABLE participant_links (
  meeting_id TEXT NOT NULL REFERENCES meetings,
  recording_id TEXT NOT NULL,
  track_id TEXT NOT NULL,
  revision INTEGER NOT NULL REFERENCES revisions,
  participant_id TEXT,
  FOREIGN KEY(recording_id, track_id) REFERENCES tracks,
  PRIMARY KEY(meeting_id, recording_id, track_id, revision)
);
CREATE TABLE invalidations (
  revision INTEGER NOT NULL REFERENCES revisions,
  meeting_id TEXT NOT NULL REFERENCES meetings,
  PRIMARY KEY(revision, meeting_id)
);
CREATE INDEX invalidations_by_meeting ON invalidations(meeting_id, revision);
''';
