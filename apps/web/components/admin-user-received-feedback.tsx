import { Star } from 'lucide-react';
import { getTranslations } from 'next-intl/server';

import { Alert, AlertDescription } from '@/components/ui/alert';
import { Badge } from '@/components/ui/badge';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';

type PersonName = {
  profile: { first_name: string | null; last_name: string | null } | null;
} | null;

export interface ReceivedMatchFeedback {
  id: string;
  showed_up: boolean;
  was_late: boolean | null;
  star_rating: number | null;
  comments: string | null;
  created_at: string;
  reviewer: PersonName;
}

export interface ReceivedRatingReference {
  id: string;
  status: string;
  rating_supported: boolean;
  response_message: string | null;
  created_at: string;
  rating_score: { label: string } | null;
  referee: PersonName;
}

function fullName(person: PersonName): string {
  return [person?.profile?.first_name, person?.profile?.last_name].filter(Boolean).join(' ');
}

export async function AdminUserLoadError() {
  const t = await getTranslations('admin.users.detail');
  return (
    <Alert variant="destructive">
      <AlertDescription>{t('loadError')}</AlertDescription>
    </Alert>
  );
}

function EmptyText({ children }: { children: React.ReactNode }) {
  return <p className="text-muted-foreground text-center py-4 m-0">{children}</p>;
}

/** `entries` is null when the request failed. */
export async function AdminUserMatchFeedbackSection({
  entries,
  formatDate,
}: {
  entries: ReceivedMatchFeedback[] | null;
  formatDate: (date: string) => string;
}) {
  const t = await getTranslations('admin.users.detail');

  return (
    <Card className="overflow-hidden">
      <CardHeader className="bg-muted/30 border-b">
        <div className="flex items-center justify-between">
          <CardTitle className="text-lg">{t('sections.matchFeedback')}</CardTitle>
          {!!entries?.length && <Badge variant="secondary">{entries.length}</Badge>}
        </div>
      </CardHeader>
      <CardContent className="pt-6">
        {!entries ? (
          <AdminUserLoadError />
        ) : entries.length === 0 ? (
          <EmptyText>{t('matchFeedback.empty')}</EmptyText>
        ) : (
          <div className="space-y-3">
            {entries.map(mf => (
              <div key={mf.id} className="border rounded-lg p-4">
                <div className="flex items-start justify-between gap-3">
                  <div className="flex-1">
                    <div className="flex items-center gap-2 mb-1 flex-wrap">
                      <Badge variant={mf.showed_up ? 'default' : 'destructive'} className="text-xs">
                        {mf.showed_up ? t('matchFeedback.showedUp') : t('matchFeedback.noShow')}
                      </Badge>
                      {mf.showed_up && mf.was_late != null && (
                        <Badge variant={mf.was_late ? 'secondary' : 'outline'} className="text-xs">
                          {mf.was_late ? t('matchFeedback.late') : t('matchFeedback.onTime')}
                        </Badge>
                      )}
                      {mf.star_rating != null && (
                        <span className="text-sm flex items-center gap-1">
                          <Star className="h-3 w-3 fill-current text-yellow-500" />
                          {mf.star_rating}/5
                        </span>
                      )}
                    </div>
                    <p className="text-sm font-medium m-0 mt-1">{fullName(mf.reviewer) || '-'}</p>
                    {mf.comments && (
                      <p className="text-sm text-muted-foreground m-0 mt-1">{mf.comments}</p>
                    )}
                  </div>
                  <span className="text-xs text-muted-foreground whitespace-nowrap">
                    {formatDate(mf.created_at)}
                  </span>
                </div>
              </div>
            ))}
          </div>
        )}
      </CardContent>
    </Card>
  );
}

/** `references` is null when the request failed. */
export async function AdminUserRatingReferences({
  references,
  formatDate,
}: {
  references: ReceivedRatingReference[] | null;
  formatDate: (date: string) => string;
}) {
  const t = await getTranslations('admin.users.detail');

  return (
    <div>
      <p className="text-sm font-semibold m-0 mb-3">{t('rating.references')}</p>
      {!references ? (
        <AdminUserLoadError />
      ) : references.length === 0 ? (
        <EmptyText>{t('rating.refEmpty')}</EmptyText>
      ) : (
        <div className="space-y-3">
          {references.map(ref => (
            <div key={ref.id} className="border rounded-lg p-4">
              <div className="flex items-start justify-between gap-3">
                <div className="flex-1">
                  <div className="flex items-center gap-2 mb-1 flex-wrap">
                    <Badge
                      variant={
                        ref.status === 'completed'
                          ? ref.rating_supported
                            ? 'default'
                            : 'destructive'
                          : 'secondary'
                      }
                      className="text-xs"
                    >
                      {t(`rating.refStatuses.${ref.status}`)}
                    </Badge>
                    {ref.status === 'completed' && (
                      <Badge
                        variant={ref.rating_supported ? 'default' : 'destructive'}
                        className="text-xs"
                      >
                        {ref.rating_supported ? t('rating.supported') : t('rating.notSupported')}
                      </Badge>
                    )}
                    {ref.rating_score && (
                      <Badge variant="outline" className="text-xs">
                        {ref.rating_score.label}
                      </Badge>
                    )}
                  </div>
                  <p className="text-sm font-medium m-0 mt-1">{fullName(ref.referee) || '-'}</p>
                  {ref.response_message && (
                    <p className="text-sm text-muted-foreground m-0 mt-1">{ref.response_message}</p>
                  )}
                </div>
                <span className="text-xs text-muted-foreground whitespace-nowrap">
                  {formatDate(ref.created_at)}
                </span>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
