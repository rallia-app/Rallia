-- In a file of its own: a new enum value cannot be used in the transaction that adds it.
ALTER TYPE public.admin_action_type_enum ADD VALUE IF NOT EXISTS 'send';
ALTER TYPE public.admin_entity_type_enum ADD VALUE IF NOT EXISTS 'email_broadcast';
ALTER TYPE public.admin_entity_type_enum ADD VALUE IF NOT EXISTS 'referral_contest';
