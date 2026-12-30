import { useMutation } from '@tanstack/react-query';
import { deleteAccount, getAccountDeletionPlan } from '@rallia/shared-services';

/** Asked at the moment of deleting, never cached: events and money move. */
export function useAccountDeletion() {
  const { mutateAsync: loadPlan, isPending: isLoadingPlan } = useMutation({
    mutationFn: getAccountDeletionPlan,
  });
  const { mutateAsync: confirmDeletion, isPending: isDeleting } = useMutation({
    mutationFn: deleteAccount,
  });
  return { loadPlan, confirmDeletion, isBusy: isLoadingPlan || isDeleting };
}
