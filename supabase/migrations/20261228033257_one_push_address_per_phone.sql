-- Takes every lock at once or none, so it cannot deadlock with a player's request.
DO $$
BEGIN
  FOR i IN 1..300 LOOP
    BEGIN
      LOCK TABLE public.player_private IN ACCESS EXCLUSIVE MODE NOWAIT;
      LOCK TABLE public.player, auth.sessions IN SHARE ROW EXCLUSIVE MODE NOWAIT;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(0.1);
    END;
  END LOOP;
  RAISE EXCEPTION 'tables still busy after 30 seconds, run it again';
END $$;

-- An account can have several phones and a phone belongs to one account. Each
-- phone is tied to the sign-in that registered it, so it goes when that ends.
CREATE TABLE public.player_push_device (
  push_token text PRIMARY KEY,
  player_id uuid NOT NULL REFERENCES public.player(id) ON DELETE CASCADE,
  session_id uuid REFERENCES auth.sessions(id) ON DELETE CASCADE,
  registered_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_player_push_device_player_id ON public.player_push_device (player_id);
CREATE INDEX idx_player_push_device_session_id ON public.player_push_device (session_id);
ALTER TABLE public.player_push_device ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.player_push_device FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.player_push_device TO service_role;
COMMENT ON TABLE public.player_push_device IS 'Server only. Written through player.expo_push_token. No session: registered before this table.';
COMMENT ON COLUMN public.player_private.expo_push_token IS 'Kept as before for the send-notification version that came before player_push_device. Drop once nothing reads it.';

-- A phone saved on two accounts stays with the one that used the app last.
INSERT INTO public.player_push_device (push_token, player_id, registered_at)
SELECT DISTINCT ON (pp.expo_push_token) pp.expo_push_token, pp.player_id, pp.updated_at
  FROM public.player_private pp
  JOIN public.player p ON p.id = pp.player_id
 WHERE pp.expo_push_token IS NOT NULL
 ORDER BY pp.expo_push_token, p.last_seen_at DESC NULLS LAST, pp.updated_at DESC;

-- Every app version registers and signs out through the player row.
CREATE OR REPLACE FUNCTION public.store_player_private_token()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_own     boolean := NEW.id IS NOT DISTINCT FROM (SELECT auth.uid());
  v_session uuid := CASE WHEN v_own THEN NULLIF(auth.jwt() ->> 'session_id', '')::uuid END;
BEGIN
  IF NEW.expo_push_token IS NOT NULL THEN
    IF v_session IS NULL OR EXISTS (SELECT 1 FROM auth.sessions WHERE id = v_session) THEN
      DELETE FROM public.player_push_device WHERE session_id = v_session AND push_token <> NEW.expo_push_token;
      INSERT INTO public.player_push_device AS d (push_token, player_id, session_id)
      VALUES (NEW.expo_push_token, NEW.id, v_session)
      ON CONFLICT (push_token) DO UPDATE
         SET player_id = EXCLUDED.player_id, session_id = EXCLUDED.session_id, registered_at = now()
       WHERE (d.player_id, d.session_id) IS DISTINCT FROM (EXCLUDED.player_id, EXCLUDED.session_id);
    END IF;
  ELSIF v_own THEN
    -- Signing out: this phone only, and push stays on for the others.
    DELETE FROM public.player_push_device WHERE player_id = NEW.id AND session_id = v_session;
    IF NOT FOUND THEN
      DELETE FROM public.player_push_device WHERE player_id = NEW.id AND session_id IS NULL;
    END IF;
    IF EXISTS (SELECT 1 FROM public.player_push_device WHERE player_id = NEW.id) THEN
      NEW.push_notifications_enabled := OLD.push_notifications_enabled;
    END IF;
  ELSE
    DELETE FROM public.player_push_device WHERE player_id = NEW.id;
  END IF;

  INSERT INTO public.player_private AS pp (player_id, expo_push_token)
  VALUES (NEW.id, NEW.expo_push_token)
  ON CONFLICT (player_id) DO UPDATE SET expo_push_token = EXCLUDED.expo_push_token, updated_at = now()
   WHERE pp.expo_push_token IS DISTINCT FROM EXCLUDED.expo_push_token;
  NEW.expo_push_token := NULL;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.store_player_private_token() FROM PUBLIC, anon, authenticated;

-- Admin alerts follow the phone.
DROP TRIGGER release_admin_device ON public.player_private;
CREATE OR REPLACE FUNCTION public.release_admin_device()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    UPDATE public.admin_device SET is_active = false
     WHERE admin_id = OLD.player_id AND push_token = OLD.push_token AND is_active;
  ELSE
    UPDATE public.admin_device SET is_active = false
     WHERE push_token = NEW.push_token AND admin_id <> NEW.player_id AND is_active;
  END IF;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.release_admin_device() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER release_admin_device AFTER INSERT OR DELETE OR UPDATE OF player_id ON public.player_push_device
  FOR EACH ROW EXECUTE FUNCTION public.release_admin_device();

-- A phone whose sign-in is gone has no account left to act as. Knowing its push
-- address, which no client can read, is what lets it go.
CREATE FUNCTION public.release_push_token(p_push_token text)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''
AS $$
  DELETE FROM public.player_push_device WHERE push_token = p_push_token;
  UPDATE public.admin_device SET is_active = false WHERE push_token = p_push_token AND is_active;
$$;
REVOKE ALL ON FUNCTION public.release_push_token(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_push_token(text) TO anon;
