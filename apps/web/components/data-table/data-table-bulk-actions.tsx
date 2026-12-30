'use client';

import { Button } from '@/components/ui/button';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { useRouter } from '@/i18n/navigation';
import { Loader2 } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { useState } from 'react';

export interface BulkActionDef {
  label: string;
  variant: 'destructive' | 'default';
  icon: React.ReactNode;
  confirmTitle: string;
  confirmDescription: string | ((count: number) => string);
  confirmLabel: string;
  loadingLabel: string;
  /** A returned message is shown before the dialog closes. */
  onExecute: (ids: string[]) => Promise<string | void>;
}

/** Opens its own dialog instead of the built-in confirmation. */
export interface BulkDialogActionDef {
  label: string;
  variant: 'destructive' | 'default';
  icon: React.ReactNode;
  onSelect: (ids: string[]) => void;
}

interface DataTableBulkActionsProps {
  selectedIds: string[];
  selectedMessage: string;
  actions: (BulkActionDef | BulkDialogActionDef)[];
  onActionComplete: () => void;
}

export function DataTableBulkActions({
  selectedIds,
  selectedMessage,
  actions,
  onActionComplete,
}: DataTableBulkActionsProps) {
  const router = useRouter();
  const t = useTranslations('common');
  const [activeAction, setActiveAction] = useState<BulkActionDef | null>(null);
  const [isExecuting, setIsExecuting] = useState(false);
  const [result, setResult] = useState<string | null>(null);

  const close = () => {
    setActiveAction(null);
    setResult(null);
  };

  const handleExecute = async () => {
    if (!activeAction) return;
    setIsExecuting(true);
    try {
      const message = await activeAction.onExecute(selectedIds);
      if (message) setResult(message);
      else close();
      onActionComplete();
      router.refresh();
    } catch (error) {
      console.error('Bulk action error:', error);
      alert(error instanceof Error ? error.message : 'Action failed');
    } finally {
      setIsExecuting(false);
    }
  };

  if (selectedIds.length === 0 && !result) return null;

  return (
    <>
      {selectedIds.length > 0 && (
        <div className="flex items-center gap-4 p-4 bg-muted/50 border-b">
          <span className="text-sm font-medium">{selectedMessage}</span>
          {actions.map((action, i) => (
            <Button
              key={i}
              variant={action.variant}
              size="sm"
              onClick={() =>
                'onSelect' in action ? action.onSelect(selectedIds) : setActiveAction(action)
              }
              disabled={isExecuting}
            >
              {action.icon}
              {action.label}
            </Button>
          ))}
        </div>
      )}

      <Dialog open={!!activeAction} onOpenChange={open => !open && close()}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{activeAction?.confirmTitle}</DialogTitle>
            <DialogDescription>
              {result ??
                (typeof activeAction?.confirmDescription === 'function'
                  ? activeAction.confirmDescription(selectedIds.length)
                  : activeAction?.confirmDescription)}
            </DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button variant="outline" onClick={close} disabled={isExecuting}>
              {result ? t('close') : t('cancel')}
            </Button>
            {!result && (
              <Button
                variant={activeAction?.variant ?? 'destructive'}
                onClick={handleExecute}
                disabled={isExecuting}
              >
                {isExecuting ? (
                  <>
                    <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                    {activeAction?.loadingLabel}
                  </>
                ) : (
                  activeAction?.confirmLabel
                )}
              </Button>
            )}
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}
