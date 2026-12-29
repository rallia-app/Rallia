-- A person asks about their own chats only.
CREATE OR REPLACE FUNCTION public.get_user_conversation_ids(user_id uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT conversation_id 
  FROM public.conversation_participant 
  WHERE player_id = user_id AND user_id = (SELECT auth.uid());
$function$;

CREATE OR REPLACE FUNCTION public.is_conversation_participant(conversation_id_param uuid, user_id_param uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.conversation_participant
    WHERE conversation_id = conversation_id_param
    AND player_id = user_id_param
    AND user_id_param = (SELECT auth.uid())
  );
$function$;
