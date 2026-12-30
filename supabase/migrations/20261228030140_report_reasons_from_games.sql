-- Alone in its file: a new enum value cannot be used in the transaction that adds it.
ALTER TYPE public.report_type_enum ADD VALUE IF NOT EXISTS 'safety' BEFORE 'other';
ALTER TYPE public.report_type_enum ADD VALUE IF NOT EXISTS 'misrepresented_level' BEFORE 'other';
