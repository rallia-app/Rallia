import type { SupabaseClient } from '@supabase/supabase-js';
import type { CoachProfile, CoachStatus } from '@rallia/shared-types';

export interface CoachApplicationInput {
  firstName: string;
  lastName: string;
  headline: string;
  bio: string;
  sportIds: string[];
  city: string;
  languages: string[];
  yearsExperience: number | null;
  certifications: string | null;
  websiteUrl: string | null;
}

/** Error codes raised by the coach RPCs, passed through to clients. */
export const COACH_ERROR_CODES = [
  'NOT_AUTHENTICATED',
  'PROFILE_NOT_FOUND',
  'NAME_REQUIRED',
  'INVALID_SPORTS',
  'COACH_SUSPENDED',
  'NOT_ADMIN',
  'INVALID_STATUS',
  'NOTE_REQUIRED',
  'COACH_NOT_FOUND',
] as const;
export type CoachErrorCode = (typeof COACH_ERROR_CODES)[number];

export class CoachServiceError extends Error {
  constructor(public code: CoachErrorCode | 'UNKNOWN') {
    super(code);
  }
}

function toCoachError(message: string | undefined): CoachServiceError {
  const code = COACH_ERROR_CODES.find(c => message?.includes(c));
  return new CoachServiceError(code ?? 'UNKNOWN');
}

export async function getCoachProfile(
  supabase: SupabaseClient,
  coachId: string
): Promise<CoachProfile | null> {
  const { data, error } = await supabase
    .from('coach_profile')
    .select('*')
    .eq('id', coachId)
    .maybeSingle();
  if (error) throw error;
  return data as CoachProfile | null;
}

export async function submitCoachApplication(
  supabase: SupabaseClient,
  input: CoachApplicationInput
): Promise<CoachProfile> {
  const { data, error } = await supabase.rpc('coach_submit_application', {
    p_first_name: input.firstName,
    p_last_name: input.lastName,
    p_headline: input.headline,
    p_bio: input.bio,
    p_sport_ids: input.sportIds,
    p_city: input.city,
    p_languages: input.languages,
    p_years_experience: input.yearsExperience ?? undefined,
    p_certifications: input.certifications ?? undefined,
    p_website_url: input.websiteUrl ?? undefined,
  });
  if (error) throw toCoachError(error.message);
  return data as CoachProfile;
}

/** Must be called with a user-scoped client: the RPC gates on is_admin(). */
export async function reviewCoach(
  supabase: SupabaseClient,
  coachId: string,
  status: Exclude<CoachStatus, 'pending'>,
  note?: string
): Promise<CoachProfile> {
  const { data, error } = await supabase.rpc('admin_review_coach', {
    p_coach_id: coachId,
    p_status: status,
    p_note: note ?? undefined,
  });
  if (error) throw toCoachError(error.message);
  return data as CoachProfile;
}
