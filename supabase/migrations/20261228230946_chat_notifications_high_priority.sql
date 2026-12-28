-- Chat notices go out as high-priority pushes: Apple holds back normal ones on a locked iPhone.
-- Body copied from 20261225015129; only the priority changes.

create or replace function notify_new_message()
returns trigger as $$
declare
  v_sender_name text;
  v_preview     text;
  v_is_announcement boolean;
  v_max_len     constant int := 178;
begin
  -- System cards that ride along with their own push.
  if NEW.metadata->>'silent' = 'true' then
    return NEW;
  end if;

  select c.conversation_type = 'announcement'
    into v_is_announcement
    from conversation c where c.id = NEW.conversation_id;

  -- Announcements fan out to every player; defer to the cron worker.
  if v_is_announcement then
    insert into announcement_fanout_job (message_id, conversation_id, sender_id)
    values (NEW.id, NEW.conversation_id, NEW.sender_id)
    on conflict (message_id) do nothing;
    return NEW;
  end if;

  select coalesce(p.first_name || ' ' || coalesce(p.last_name, ''), p.first_name, 'Someone')
    into v_sender_name
    from profile p where p.id = NEW.sender_id;

  v_preview := CASE
    WHEN char_length(NEW.content) > v_max_len
      THEN rtrim(left(NEW.content, v_max_len), E' \t\n\r') || '…'
    ELSE NEW.content
  END;

  insert into notification (user_id, type, target_id, title, body, payload, priority, read_at)
  select
    cp.player_id,
    'new_message'::notification_type_enum,
    NEW.conversation_id,
    CASE
      WHEN public.lt_user_is_fr(cp.player_id)
        THEN 'Message de ' || v_sender_name
      ELSE 'Message from ' || v_sender_name
    END,
    v_preview,
    jsonb_build_object(
      'conversationId', NEW.conversation_id,
      'senderName', v_sender_name,
      'messagePreview', v_preview,
      'messageType', NEW.message_type,
      'facilityName', NEW.metadata->>'facility_name',
      'courtLabel', NEW.metadata->>'court_label'
    ),
    'high'::notification_priority_enum,
    now()
  from conversation_participant cp
  left join active_conversation ac on ac.player_id = cp.player_id
  where cp.conversation_id = NEW.conversation_id
    and cp.player_id != NEW.sender_id
    and cp.player_id is distinct from (NEW.metadata->>'suppress_notification_for')::uuid
    and cp.is_muted = false
    and (
      NEW.sender_id <> all ((select private.hidden_sender_ids(cp.player_id))::uuid[])
      or private.is_planning_card(NEW.message_type, NEW.conversation_id)
    )
    and (
      ac.player_id is null
      or ac.conversation_id is distinct from NEW.conversation_id
      or ac.active_at <= now() - interval '60 seconds'
    );

  return NEW;
end;
$$ language plpgsql security definer;
