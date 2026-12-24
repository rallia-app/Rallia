'use client';

import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent } from '@/components/ui/card';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { Label } from '@/components/ui/label';
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select';
import { Skeleton } from '@/components/ui/skeleton';
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from '@/components/ui/table';
import { Textarea } from '@/components/ui/textarea';
import { useBans, type BanFilters, type PlayerBan } from '@rallia/shared-hooks';
import { useTranslations } from 'next-intl';
import { useCallback, useState } from 'react';

export function BansDataTable() {
  const t = useTranslations('admin.moderation');
  const [filters, setFiltersState] = useState<BanFilters>({});
  const tSuspension = useTranslations('admin.suspension');
  const [lifting, setLifting] = useState<PlayerBan | null>(null);
  const [liftReason, setLiftReason] = useState('');
  const [isLifting, setIsLifting] = useState(false);
  const [liftFailed, setLiftFailed] = useState(false);

  const { bans, activeBansCount, isLoading, hasMore, setFilters, loadMore, liftSuspension } =
    useBans({ filters });

  const handleFilterChange = useCallback(
    (key: keyof BanFilters, value: string | undefined) => {
      const newFilters: BanFilters = { ...filters };
      if (key === 'isActive') {
        newFilters.isActive = value === 'all' ? undefined : value === 'true';
      } else if (key === 'banType') {
        newFilters.banType = value === 'all' ? undefined : (value as BanFilters['banType']);
      }
      setFiltersState(newFilters);
      setFilters(newFilters);
    },
    [filters, setFilters]
  );

  const closeLift = () => {
    setLifting(null);
    setLiftReason('');
    setLiftFailed(false);
  };

  const handleLift = async () => {
    if (!lifting) return;
    setIsLifting(true);
    const lifted = await liftSuspension(lifting.player_id, liftReason || undefined);
    setIsLifting(false);
    if (lifted) closeLift();
    else setLiftFailed(true);
  };

  return (
    <div className="flex flex-col gap-4">
      <div>
        <Badge variant="outline" className="text-xs">
          {t('activeBans')}: {activeBansCount}
        </Badge>
      </div>

      {/* Filters */}
      <div className="flex flex-wrap items-center gap-3">
        <Select
          value={filters.isActive === undefined ? 'all' : String(filters.isActive)}
          onValueChange={v => handleFilterChange('isActive', v)}
        >
          <SelectTrigger className="w-[140px]">
            <SelectValue placeholder={t('filterStatus')} />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="all">{t('filterStatus')}</SelectItem>
            <SelectItem value="true">{t('active')}</SelectItem>
            <SelectItem value="false">{t('revoked')}</SelectItem>
          </SelectContent>
        </Select>

        <Select
          value={filters.banType ?? 'all'}
          onValueChange={v => handleFilterChange('banType', v)}
        >
          <SelectTrigger className="w-[160px]">
            <SelectValue placeholder={t('banTypeLabel')} />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="all">{t('banTypeLabel')}</SelectItem>
            <SelectItem value="temporary">{t('banType.temporary')}</SelectItem>
            <SelectItem value="permanent">{t('banType.permanent')}</SelectItem>
          </SelectContent>
        </Select>
      </div>

      {/* Table */}
      {isLoading && bans.length === 0 ? (
        <Card>
          <CardContent className="py-6">
            <div className="space-y-3">
              {Array.from({ length: 5 }).map((_, i) => (
                <Skeleton key={i} className="h-12 w-full" />
              ))}
            </div>
          </CardContent>
        </Card>
      ) : bans.length === 0 ? (
        <Card>
          <CardContent className="flex items-center justify-center py-12">
            <p className="text-muted-foreground m-0">{t('noBans')}</p>
          </CardContent>
        </Card>
      ) : (
        <>
          <div className="rounded-md border">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>{t('player')}</TableHead>
                  <TableHead>{t('banTypeLabel')}</TableHead>
                  <TableHead>{t('reasonLabel')}</TableHead>
                  <TableHead>{t('bannedOn')}</TableHead>
                  <TableHead>{t('expiresOn')}</TableHead>
                  <TableHead>{t('filterStatus')}</TableHead>
                  <TableHead className="w-[100px]" />
                </TableRow>
              </TableHeader>
              <TableBody>
                {bans.map(ban => (
                  <TableRow key={ban.id}>
                    <TableCell className="font-medium">
                      {ban.player_name ?? ban.player_id}
                    </TableCell>
                    <TableCell>
                      <Badge variant="outline" className="text-xs">
                        {t(`banType.${ban.ban_type}`)}
                      </Badge>
                    </TableCell>
                    <TableCell className="max-w-[200px] truncate text-sm">
                      {ban.reason_code && t(`reportType.${ban.reason_code}`)}
                      {ban.reason !== ban.reason_code && (
                        <span className="text-muted-foreground block truncate">
                          {ban.reason || t('noReason')}
                        </span>
                      )}
                    </TableCell>
                    <TableCell className="text-muted-foreground text-sm">
                      {new Date(ban.start_date).toLocaleDateString()}
                    </TableCell>
                    <TableCell className="text-muted-foreground text-sm">
                      {ban.end_date ? new Date(ban.end_date).toLocaleDateString() : '—'}
                    </TableCell>
                    <TableCell>
                      <Badge
                        className={`text-xs border-0 ${
                          ban.is_active
                            ? 'bg-red-100 text-red-700 dark:bg-red-950 dark:text-red-400'
                            : 'bg-gray-100 text-gray-600 dark:bg-gray-900 dark:text-gray-400'
                        }`}
                      >
                        {ban.is_active ? t('active') : t('revoked')}
                      </Badge>
                      {ban.is_active && !ban.enforced && (
                        <Badge
                          variant="outline"
                          className="ml-1 text-xs"
                          title={tSuspension('notBlockingHelp')}
                        >
                          {tSuspension('notBlocking')}
                        </Badge>
                      )}
                    </TableCell>
                    <TableCell>
                      {ban.is_active && (
                        <Button
                          variant="ghost"
                          size="sm"
                          className="text-destructive hover:text-destructive"
                          onClick={() => setLifting(ban)}
                        >
                          {tSuspension('lift')}
                        </Button>
                      )}
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>

          {hasMore && (
            <div className="flex justify-center">
              <Button variant="outline" onClick={() => loadMore()}>
                {t('loadMore')}
              </Button>
            </div>
          )}
        </>
      )}

      <Dialog open={!!lifting} onOpenChange={open => !open && closeLift()}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>{tSuspension('liftTitle')}</DialogTitle>
            <DialogDescription>{tSuspension('liftConfirmGeneric')}</DialogDescription>
          </DialogHeader>
          <div className="space-y-1.5 py-2">
            <Label htmlFor="lift-note">{tSuspension('noteLabel')}</Label>
            <Textarea
              id="lift-note"
              value={liftReason}
              onChange={e => setLiftReason(e.target.value)}
              rows={2}
            />
            {liftFailed && (
              <p className="text-destructive m-0 text-sm">{tSuspension('liftError')}</p>
            )}
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={closeLift} disabled={isLifting}>
              {t('cancel')}
            </Button>
            <Button onClick={handleLift} disabled={isLifting}>
              {isLifting ? tSuspension('lifting') : tSuspension('lift')}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
