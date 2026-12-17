import type { Metadata } from 'next';
import { getTranslations } from 'next-intl/server';
import type { CoachStatus } from '@rallia/shared-types';

import { CoachReviewActions } from '@/components/coach/coach-review-actions';
import { Badge } from '@/components/ui/badge';
import { Card, CardContent } from '@/components/ui/card';
import { Link } from '@/i18n/navigation';
import { requireAdminRole } from '@/lib/admin-rbac.server';
import { createServiceRoleClient } from '@/lib/supabase/server';

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations('admin.coaches');
  return { title: `${t('title')} - Rallia` };
}

const STATUSES: CoachStatus[] = ['pending', 'approved', 'rejected', 'suspended'];

type Props = { searchParams: Promise<{ status?: string }> };

export default async function AdminCoachesPage({ searchParams }: Props) {
  await requireAdminRole(['super_admin', 'moderator']);
  const t = await getTranslations('admin.coaches');
  const { status: statusParam } = await searchParams;
  const status: CoachStatus = STATUSES.includes(statusParam as CoachStatus)
    ? (statusParam as CoachStatus)
    : 'pending';

  const adminDb = createServiceRoleClient();
  const [{ data: coaches }, { data: sports }, { data: counts }] = await Promise.all([
    adminDb
      .from('coach_profile')
      .select('*, profile:profile!coach_profile_id_fkey(first_name, last_name, email)')
      .eq('status', status)
      .order('submitted_at', { ascending: status === 'pending' })
      .limit(200),
    adminDb.from('sport').select('id, display_name'),
    adminDb.from('coach_profile').select('status'),
  ]);

  const sportName = new Map((sports ?? []).map(s => [s.id, s.display_name]));
  const countBy = new Map<string, number>();
  for (const row of counts ?? []) countBy.set(row.status, (countBy.get(row.status) ?? 0) + 1);

  return (
    <div className="flex w-full flex-col gap-6">
      <div>
        <h1 className="text-3xl font-bold">{t('title')}</h1>
        <p className="mt-1 text-sm text-muted-foreground">{t('subtitle')}</p>
      </div>

      <div className="flex flex-wrap gap-2">
        {STATUSES.map(s => (
          <Link
            key={s}
            href={`/admin/coaches?status=${s}`}
            className={`rounded-full border px-3 py-1 text-sm ${
              s === status ? 'border-primary bg-primary text-primary-foreground' : 'hover:bg-muted'
            }`}
          >
            {t(`tabs.${s}`)} ({countBy.get(s) ?? 0})
          </Link>
        ))}
      </div>

      {(coaches ?? []).length === 0 ? (
        <Card>
          <CardContent className="py-10 text-center text-muted-foreground">
            {t('empty')}
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-3">
          {(coaches ?? []).map(coach => {
            const p = coach.profile as {
              first_name: string | null;
              last_name: string | null;
              email: string;
            } | null;
            const name = [p?.first_name, p?.last_name].filter(Boolean).join(' ') || coach.id;
            return (
              <Card key={coach.id}>
                <CardContent className="flex flex-col gap-3 p-4">
                  <div className="flex flex-wrap items-start justify-between gap-2">
                    <div>
                      <Link
                        href={`/admin/users/${coach.id}`}
                        className="font-semibold text-primary hover:underline"
                      >
                        {name}
                      </Link>
                      <p className="m-0 text-sm text-muted-foreground">
                        {p?.email} · {coach.city}
                      </p>
                    </div>
                    <span className="whitespace-nowrap text-xs text-muted-foreground">
                      {t('submittedAt', {
                        date: new Date(coach.submitted_at).toLocaleDateString(),
                      })}
                    </span>
                  </div>

                  <p className="m-0 font-medium">{coach.headline}</p>
                  <p className="m-0 whitespace-pre-line text-sm">{coach.bio}</p>

                  <div className="flex flex-wrap gap-2">
                    {coach.sport_ids.map(id => (
                      <Badge key={id} variant="secondary">
                        {sportName.get(id) ?? id}
                      </Badge>
                    ))}
                    {coach.languages.map(l => (
                      <Badge key={l} variant="outline">
                        {l.toUpperCase()}
                      </Badge>
                    ))}
                    {coach.years_experience != null && (
                      <Badge variant="outline">
                        {t('experience', { years: coach.years_experience })}
                      </Badge>
                    )}
                  </div>

                  {coach.certifications && (
                    <p className="m-0 text-sm">
                      <span className="text-muted-foreground">{t('certifications')}: </span>
                      {coach.certifications}
                    </p>
                  )}
                  {coach.website_url && (
                    <a
                      href={coach.website_url}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="text-sm text-primary hover:underline"
                    >
                      {coach.website_url}
                    </a>
                  )}
                  {coach.review_note && (
                    <p className="m-0 text-sm">
                      <span className="text-muted-foreground">{t('reviewNote')}: </span>
                      {coach.review_note}
                    </p>
                  )}

                  <CoachReviewActions coachId={coach.id} status={coach.status} />
                </CardContent>
              </Card>
            );
          })}
        </div>
      )}
    </div>
  );
}
