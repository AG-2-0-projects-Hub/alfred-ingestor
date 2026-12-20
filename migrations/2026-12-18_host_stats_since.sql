-- Host stats counted from a start date (restyle D1: "Este mes James respondió N
-- mensajes"). Same fields and rules as get_host_stats(), which stays as it is for
-- the all-time numbers. If the 3 min/reply estimate changes, change it in both.
-- Read-only and additive. Undo: DROP FUNCTION public.get_host_stats_since(timestamptz);
CREATE OR REPLACE FUNCTION public.get_host_stats_since(p_since timestamptz)
RETURNS json
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  WITH msgs AS (
    SELECT m.conversation_id, m.sender_type, m.is_escalated_interaction
    FROM messages m
    JOIN conversations c ON c.id = m.conversation_id
    JOIN properties p ON p.id = c.property_id
    WHERE p.owner_id = auth.uid() AND m.created_at >= p_since
  ),
  replies AS (
    SELECT count(*) AS n FROM msgs WHERE sender_type = 'ai'
  ),
  -- Conversations where the guest wrote since p_since.
  answered AS (
    SELECT DISTINCT conversation_id FROM msgs WHERE sender_type = 'guest'
  ),
  escalated AS (
    SELECT count(DISTINCT conversation_id) AS n FROM msgs
    WHERE is_escalated_interaction = true
      AND conversation_id IN (SELECT conversation_id FROM answered)
  ),
  guests AS (
    SELECT count(*) AS n FROM answered
  )
  SELECT json_build_object(
    'alfred_replies', (SELECT n FROM replies),
    'guests_helped', (SELECT n FROM guests),
    'hours_saved', round((SELECT n FROM replies)::numeric * 3.0 / 60.0, 1),
    'autopilot_rate', CASE WHEN (SELECT n FROM guests) > 0
      THEN round((((SELECT n FROM guests) - (SELECT n FROM escalated))::numeric
        / (SELECT n FROM guests)) * 100, 0)
      ELSE NULL END,
    'property_count', (SELECT count(*) FROM properties
      WHERE owner_id = auth.uid() AND deleted_at IS NULL)
  );
$function$;

REVOKE ALL ON FUNCTION public.get_host_stats_since(timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_host_stats_since(timestamptz) TO authenticated, service_role;
