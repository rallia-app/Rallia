-- Rallia-run entries paid while entry_tax_mode was 'none' were collected tax-included
-- (Séries 1/2 and pre-flip Série 3 rows): record the GST/QST already inside the 15 $.
-- Same arithmetic as the begin RPC; filters on 'none', so it only ever touches untaxed rows.
DO $$
DECLARE
    v_flipped_t  integer := 0;
    v_flipped_s  integer := 0;
    v_backfilled integer := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.profile WHERE is_house_organizer) THEN
        RAISE NOTICE 'No house organizer here, nothing to backfill.';
        RETURN;
    END IF;

    WITH flipped AS (
        UPDATE public.tournaments t
           SET entry_tax_mode = 'included', updated_at = now()
          FROM public.profile pr
         WHERE pr.id = t.organizer_id AND pr.is_house_organizer
           AND t.entry_tax_mode = 'none'
        RETURNING t.id, t.organizer_id
    )
    INSERT INTO public.leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_before, payload_after)
    SELECT 'tournament', f.id, 'set_entry_tax_mode', f.organizer_id,
           jsonb_build_object('entry_tax_mode', 'none'),
           jsonb_build_object('entry_tax_mode', 'included', 'via', 'migration')
      FROM flipped f;
    GET DIAGNOSTICS v_flipped_t = ROW_COUNT;

    UPDATE public.seasons s
       SET entry_tax_mode = 'included', updated_at = now()
      FROM public.leagues l JOIN public.profile pr ON pr.id = l.organizer_id
     WHERE l.id = s.league_id AND pr.is_house_organizer
       AND s.entry_tax_mode = 'none';
    GET DIAGNOSTICS v_flipped_s = ROW_COUNT;

    UPDATE public.lt_registration_payment p
       SET entry_tax_cents = public.compute_entry_tax_cents(
                                 GREATEST(p.entry_cents - p.credit_applied_cents, 0), 'included'),
           entry_tax_mode  = 'included',
           updated_at      = now()
      FROM public.profile pr
     WHERE pr.id = p.organizer_id AND pr.is_house_organizer
       AND p.entry_tax_mode = 'none';
    GET DIAGNOSTICS v_backfilled = ROW_COUNT;

    RAISE NOTICE 'entry tax backfill: % tournament(s), % season(s), % payment row(s)',
                 v_flipped_t, v_flipped_s, v_backfilled;
END $$;
