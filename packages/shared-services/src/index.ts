/**
 * Shared Services - Barrel Export
 */

export * from './supabase';
export * from './suspension';
export * from './auth';
export * from './database';
export * from './sports';
// verification.ts is deprecated - use useAuth hook from @rallia/shared-hooks instead
// export * from './verification';
export * from './usta';
export * from './dupr';
export * from './logger';
export * from './notifications';
export * from './matches';
export * from './feedback';
export * from './facilities';
export * from './courts';
export * from './availability';
export * from './players';
export * from './reputation';
export * from './shared-contacts';
export * from './match-share';
export * from './groups';
export * from './communities';
export * from './chat';
export * from './tournaments';
export * from './leagues';
export * from './events';
export * from './leaderboard';
export * from './policy-consent';
// Reports - explicit exports to avoid conflicts with admin/moderationService
export {
  createReport as createUserReport,
  uploadReportPhotos,
  getMyReports as getUserReports,
  REPORT_REASON_LABELS,
} from './reports';
export type {
  CreateReportParams as CreateUserReportParams,
  ReportReason,
  PlayerReportType,
} from './reports';
export { createFacilityReport } from './reports';
export type { FacilityReportReason, CreateFacilityReportParams } from './reports';
export { createProofReport } from './reports';
export type { ProofReportReason, CreateProofReportParams } from './reports';
// Bookings - client-safe exports (types, validation, status, policy)
// For server-side functions (createBooking, cancelBooking), use web app's lib/bookings
export * from './bookings';
export * from './programs';
export * from './tour';
export * from './feedback';
export * from './admin';
export * from './referral';
export * from './milestone';
export * from './invitation';
export * from './review';
export * from './markets';

// Export default DatabaseService
export { default } from './database';
export { default as DatabaseService } from './database';
