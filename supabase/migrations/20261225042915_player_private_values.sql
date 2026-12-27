-- Two player columns are for the server only, but player rows are readable by
-- signed-in players and installed apps still select every column. The values move
-- to a table no client can read; the columns stay, always empty.
CREATE TABLE public.player_private (
  player_id uuid PRIMARY KEY REFERENCES public.player(id) ON DELETE CASCADE,
  expo_push_token text,
  certified_organizer_notes text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_player_private_expo_push_token ON public.player_private (expo_push_token) WHERE expo_push_token IS NOT NULL;
ALTER TABLE public.player_private ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.player_private FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.player_private TO service_role;
COMMENT ON TABLE public.player_private IS 'Server only. Written through player.expo_push_token and player.certified_organizer_notes.';

INSERT INTO public.player_private (player_id, expo_push_token, certified_organizer_notes)
SELECT id, expo_push_token, certified_organizer_notes
  FROM public.player
 WHERE expo_push_token IS NOT NULL OR certified_organizer_notes IS NOT NULL;

ALTER TABLE public.player DISABLE TRIGGER update_player_updated_at;
UPDATE public.player SET expo_push_token = NULL, certified_organizer_notes = NULL
 WHERE expo_push_token IS NOT NULL OR certified_organizer_notes IS NOT NULL;
ALTER TABLE public.player ENABLE TRIGGER update_player_updated_at;

-- Apps register and clear their push address through the player row: catch the
-- value there, store it, and leave the readable column empty.
CREATE FUNCTION public.store_player_private_token()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  INSERT INTO public.player_private AS pp (player_id, expo_push_token)
  VALUES (NEW.id, NEW.expo_push_token)
  ON CONFLICT (player_id) DO UPDATE SET expo_push_token = EXCLUDED.expo_push_token, updated_at = now()
   WHERE pp.expo_push_token IS DISTINCT FROM EXCLUDED.expo_push_token;
  NEW.expo_push_token := NULL;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.store_player_private_token() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER store_player_private_token BEFORE UPDATE OF expo_push_token ON public.player
  FOR EACH ROW EXECUTE FUNCTION public.store_player_private_token();

CREATE FUNCTION public.store_player_private_notes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  INSERT INTO public.player_private AS pp (player_id, certified_organizer_notes)
  VALUES (NEW.id, NEW.certified_organizer_notes)
  ON CONFLICT (player_id) DO UPDATE SET certified_organizer_notes = EXCLUDED.certified_organizer_notes, updated_at = now()
   WHERE pp.certified_organizer_notes IS DISTINCT FROM EXCLUDED.certified_organizer_notes;
  NEW.certified_organizer_notes := NULL;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.store_player_private_notes() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER store_player_private_notes BEFORE UPDATE OF certified_organizer_notes ON public.player
  FOR EACH ROW WHEN (NOT private.is_client_write()) EXECUTE FUNCTION public.store_player_private_notes();

-- A new row goes through the same two triggers.
CREATE FUNCTION public.store_new_player_private_values()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  UPDATE public.player
     SET expo_push_token = NEW.expo_push_token, certified_organizer_notes = NEW.certified_organizer_notes
   WHERE id = NEW.id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.store_new_player_private_values() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER store_new_player_private_values AFTER INSERT ON public.player
  FOR EACH ROW WHEN (NEW.expo_push_token IS NOT NULL OR NEW.certified_organizer_notes IS NOT NULL)
  EXECUTE FUNCTION public.store_new_player_private_values();
