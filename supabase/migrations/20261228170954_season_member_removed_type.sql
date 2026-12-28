-- Own file: a new enum value cannot be used in the transaction that adds it.
ALTER TYPE public.notification_type_enum ADD VALUE IF NOT EXISTS 'season_member_removed';
