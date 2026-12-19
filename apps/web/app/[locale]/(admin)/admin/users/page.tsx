import { AdminsDataTable, type TransformedAdmin } from '@/components/admins-data-table';
import {
  PlayersDataTable,
  PlayersFilters,
  type TransformedPlayer,
} from '@/components/players-data-table';
import { UrlTabs } from '@/components/url-tabs';
import { Card, CardContent } from '@/components/ui/card';
import { TabsContent } from '@/components/ui/tabs';
import { UserInvitationButton } from '@/components/user-invitation-button';
import { buildTableQuery } from '@/lib/supabase-table-query';
import { parseTableParams } from '@/lib/table-params';
import { createClient, createServiceRoleClient } from '@/lib/supabase/server';
import { Users } from 'lucide-react';
import type { Metadata } from 'next';
import { getLocale, getTranslations } from 'next-intl/server';
import { canPerformAction } from '@/lib/admin-rbac';
import { getAdminRole } from '@/lib/supabase/check-admin';
import type { AdminRole } from '@rallia/shared-hooks';
import { redirect } from 'next/navigation';

interface AdminWithProfile {
  id: string;
  role: 'super_admin' | 'moderator' | 'support';
  assigned_at: string;
  notes: string | null;
  profile: {
    first_name: string;
    last_name: string | null;
    display_name: string | null;
    is_active: boolean;
    created_at: string;
  } | null;
}

// Starts from profile so signups who never reached the player step still show.
interface ProfileWithPlayer {
  id: string;
  first_name: string | null;
  last_name: string | null;
  display_name: string | null;
  email: string;
  phone: string | null;
  is_active: boolean;
  account_status: string | null;
  onboarding_completed: boolean | null;
  created_at: string;
  player: {
    gender: string | null;
    playing_hand: string | null;
    city: string | null;
    province: string | null;
    country: string | null;
    reputation_score: number;
    last_seen_at: string | null;
  } | null;
}

const PLAYER_SORT_FIELDS = ['reputation_score', 'last_seen_at'];

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations('admin.users');
  return {
    title: t('titleMeta'),
    description: t('descriptionMeta'),
  };
}

export default async function AdminUsersPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const t = await getTranslations('admin.users');
  const locale = await getLocale();
  const supabase = await createClient();
  const params = await searchParams;

  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    redirect(`/${locale}/admin/sign-in`);
  }

  const adminRole = (await getAdminRole(user.id)) as AdminRole;
  const canInvite = canPerformAction(adminRole, 'invitations:create');
  const canManagePlayers = canPerformAction(adminRole, 'players:suspend');
  const adminDb = createServiceRoleClient();

  const activeTab = (params.tab as string) || 'admins';
  const tableParams = parseTableParams(params);
  tableParams.pageSize = 12;

  // --- Admins data ---
  let adminsResult: {
    data: TransformedAdmin[];
    total: number;
    page: number;
    pageSize: number;
    totalPages: number;
  } | null = null;
  let adminsError: string | null = null;

  if (activeTab === 'admins') {
    if (!tableParams.sortBy) {
      tableParams.sortBy = 'assigned_at';
      tableParams.sortOrder = 'desc';
    }

    try {
      const query = adminDb
        .from('admin')
        .select(
          `
          id,
          role,
          assigned_at,
          notes,
          profile (
            first_name,
            last_name,
            display_name,
            is_active,
            created_at
          )
        `,
          { count: 'exact' }
        )
        .neq('id', user.id);

      const result = await buildTableQuery<AdminWithProfile>(query, tableParams, {
        allowedSortFields: ['role', 'assigned_at'],
        allowedFilterFields: ['role'],
      });

      adminsResult = {
        ...result,
        data: result.data.map(admin => ({
          id: admin.id,
          role: admin.role,
          assigned_at: admin.assigned_at,
          first_name: admin.profile?.first_name || null,
          last_name: admin.profile?.last_name || null,
          display_name: admin.profile?.display_name || null,
          is_active: admin.profile?.is_active ?? true,
          created_at: admin.profile?.created_at || admin.assigned_at,
          email: '',
        })),
      };
    } catch (error) {
      console.error('Error fetching admins:', error);
      adminsError = t('table.error');
    }
  }

  // --- Players data ---
  let playersResult: {
    data: TransformedPlayer[];
    total: number;
    page: number;
    pageSize: number;
    totalPages: number;
  } | null = null;
  let playersError: string | null = null;

  if (activeTab === 'players') {
    if (!tableParams.sortBy) {
      tableParams.sortBy = 'created_at';
      tableParams.sortOrder = 'desc';
    }

    try {
      const query = adminDb
        .from('profile')
        .select(
          `
          id,
          first_name,
          last_name,
          display_name,
          email,
          phone,
          is_active,
          account_status,
          onboarding_completed,
          created_at,
          player!player_id_fkey (
            gender,
            playing_hand,
            city,
            province,
            country,
            reputation_score,
            last_seen_at
          )
        `,
          { count: 'exact' }
        )
        .eq('is_demo', false);

      // Filters handled here; buildTableQuery only knows top-level columns
      const nameFilter = tableParams.filters?.name_like?.replace(/[,()]/g, ' ').trim();
      if (nameFilter) {
        query.or(
          `first_name.ilike.%${nameFilter}%,last_name.ilike.%${nameFilter}%,email.ilike.%${nameFilter}%`
        );
      }
      delete tableParams.filters.name_like;

      const statusFilter = tableParams.filters?.account_status;
      if (statusFilter) {
        query.eq(
          'account_status',
          statusFilter as 'active' | 'suspended' | 'deleted' | 'pending_verification'
        );
        delete tableParams.filters.account_status;
      }

      const onboardingFilter = tableParams.filters?.onboarding;
      if (onboardingFilter === 'completed') query.eq('onboarding_completed', true);
      else if (onboardingFilter === 'incomplete') query.not('onboarding_completed', 'is', true);
      delete tableParams.filters.onboarding;

      const genderFilter = tableParams.filters?.gender;
      if (genderFilter) {
        query
          .eq('player.gender', genderFilter as 'male' | 'female' | 'other')
          .not('player', 'is', null);
        delete tableParams.filters.gender;
      }

      if (tableParams.sortBy && PLAYER_SORT_FIELDS.includes(tableParams.sortBy)) {
        query.order(`player(${tableParams.sortBy})`, {
          ascending: tableParams.sortOrder === 'asc',
          nullsFirst: false,
        });
      }

      const result = await buildTableQuery<ProfileWithPlayer>(query, tableParams, {
        allowedSortFields: ['created_at'],
      });

      playersResult = {
        ...result,
        data: result.data.map(profile => ({
          id: profile.id,
          first_name: profile.first_name || null,
          last_name: profile.last_name || null,
          display_name: profile.display_name || null,
          email: profile.email || '',
          phone: profile.phone || null,
          gender: profile.player?.gender ?? null,
          playing_hand: profile.player?.playing_hand ?? null,
          city: profile.player?.city ?? null,
          province: profile.player?.province ?? null,
          country: profile.player?.country ?? null,
          reputation_score: profile.player?.reputation_score ?? 0,
          is_active: profile.is_active ?? true,
          account_status: profile.account_status || null,
          onboarding_completed: profile.onboarding_completed ?? null,
          last_seen_at: profile.player?.last_seen_at ?? null,
          created_at: profile.created_at,
        })),
      };
    } catch (error) {
      console.error('Error fetching players:', error);
      playersError = t('players.table.error');
    }
  }

  const tabs = [
    { value: 'admins', label: t('tabs.admins') },
    { value: 'players', label: t('tabs.players') },
    { value: 'organizationMembers', label: t('tabs.organizationMembers') },
  ];

  return (
    <div className="flex flex-col w-full gap-8 h-full">
      <div className="flex items-start justify-between">
        <div>
          <h1 className="text-3xl font-bold">{t('title')}</h1>
          <p className="text-muted-foreground mt-2 mb-0">{t('description')}</p>
        </div>
        {canInvite && <UserInvitationButton />}
      </div>

      <UrlTabs tabs={tabs} activeTab={activeTab}>
        <TabsContent value="admins" className="mt-6">
          {adminsError ? (
            <Card className="overflow-hidden">
              <CardContent className="pt-6">
                <p className="text-destructive m-0">{adminsError}</p>
              </CardContent>
            </Card>
          ) : adminsResult ? (
            <AdminsDataTable
              admins={adminsResult.data}
              currentPage={adminsResult.page}
              totalPages={adminsResult.totalPages}
              totalItems={adminsResult.total}
              pageSize={adminsResult.pageSize}
              sortBy={tableParams.sortBy ?? undefined}
              sortOrder={tableParams.sortOrder ?? undefined}
            />
          ) : null}
        </TabsContent>

        <TabsContent value="organizationMembers" className="mt-6">
          <Card className="overflow-hidden">
            <CardContent className="flex flex-col items-center justify-center py-12">
              <Users className="h-12 w-12 text-muted-foreground/50 mb-4" />
              <p className="text-muted-foreground m-0">{t('tabs.comingSoon')}</p>
            </CardContent>
          </Card>
        </TabsContent>

        <TabsContent value="players" className="mt-6">
          <div className="flex flex-col gap-3">
            <PlayersFilters />
            {playersError ? (
              <Card className="overflow-hidden">
                <CardContent className="pt-6">
                  <p className="text-destructive m-0">{playersError}</p>
                </CardContent>
              </Card>
            ) : playersResult ? (
              <PlayersDataTable
                players={playersResult.data}
                currentPage={playersResult.page}
                totalPages={playersResult.totalPages}
                totalItems={playersResult.total}
                pageSize={playersResult.pageSize}
                sortBy={tableParams.sortBy ?? undefined}
                sortOrder={tableParams.sortOrder ?? undefined}
                readOnly={!canManagePlayers}
              />
            ) : null}
          </div>
        </TabsContent>
      </UrlTabs>
    </div>
  );
}
