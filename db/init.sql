-- Initial schema (also created/updated by backend worker on startup)
CREATE TABLE IF NOT EXISTS votes (
  id VARCHAR(255) PRIMARY KEY NOT NULL,
  vote VARCHAR(8) NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_votes_vote ON votes (vote);

-- Aggregated totals for Grafana / API (unique voters = rows in votes)
CREATE OR REPLACE VIEW vote_totals AS
SELECT
  COUNT(*)::int AS total_votes,
  COUNT(*) FILTER (WHERE vote = 'a')::int AS cats,
  COUNT(*) FILTER (WHERE vote = 'b')::int AS dogs
FROM votes;
