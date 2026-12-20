import { useState } from 'react';
import ConfirmDialog from '../../components/ConfirmDialog/ConfirmDialog';
import Checkbox from '../../components/Checkbox/Checkbox';
import { PROVIDER } from '../../lib/providerTypes';
import log from '../../lib/log';

/**
 * Confirms removing a connected account from this device. A Google account can
 * also have its grant ended at Google, which signs inbox2 out on every device,
 * so that is a choice and off by default. The revoke runs BEFORE the removal:
 * removing deletes the token the revoke needs.
 */
export default function RemoveAccountDialog({ account, onRemoved, onCancel }) {
  const [revoke, setRevoke] = useState(false);
  const [revokeFailed, setRevokeFailed] = useState(false);
  const [busy, setBusy] = useState(false);

  const confirm = async () => {
    if (busy) return;
    setBusy(true);
    try {
      const { invoke } = await import('@tauri-apps/api/core');
      // After a failed revoke the same button removes the account anyway.
      if (revoke && !revokeFailed) {
        try {
          // "not_supported" (no revoke at this provider) needs nothing more here.
          await invoke('revoke_account_grant', { accountKey: account.key });
        } catch (e) {
          log.warn('Accounts', `revoke failed: ${e?.message || e}`);
          setRevokeFailed(true);
          return;
        }
      }
      await invoke('remove_external_account', { accountKey: account.key });
      onRemoved(account.key);
    } finally {
      setBusy(false);
    }
  };

  const name = account?.email_address || account?.display_name;
  return (
    <ConfirmDialog
      open={!!account}
      title="Remove this account?"
      message={revokeFailed
        ? 'Google did not end the access. You can still remove the account from this device.'
        : `${name} leaves this device with its mail, calendar and attachments. The mailbox itself keeps everything.`}
      confirmLabel={revokeFailed ? 'Remove anyway' : 'Remove account'}
      onConfirm={confirm}
      onCancel={onCancel}
    >
      {account?.provider_type === PROVIDER.GMAIL && !revokeFailed && (
        <Checkbox checked={revoke} onChange={(e) => setRevoke(e.target.checked)}>
          Also end inbox2&apos;s access to this Google account on all your devices
        </Checkbox>
      )}
    </ConfirmDialog>
  );
}
