-- Apps before 1.3.0 are asked to update from the store. Never lowers the minimum.
UPDATE public.app_min_version
   SET min_supported_version = '1.3.0', updated_at = now()
 WHERE string_to_array(min_supported_version, '.')::int[] < ARRAY[1, 3, 0];
