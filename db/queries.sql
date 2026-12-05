-- Handy PostgreSQL queries for total votes

-- Live totals (view)
SELECT * FROM vote_totals;

-- Equivalent without the view
SELECT
  COUNT(*)::int AS total_votes,
  COUNT(*) FILTER (WHERE vote = 'a')::int AS cats,
  COUNT(*) FILTER (WHERE vote = 'b')::int AS dogs
FROM votes;

-- Recent votes
SELECT id, vote, created_at, updated_at
FROM votes
ORDER BY updated_at DESC
LIMIT 20;
