export interface AdminDeviceRow {
  admin_id: string;
  push_token: string;
  platform: string;
  admin: { role: string } | null;
}

/** An alert goes to the roles it names; without a list, to super admins only. */
export function devicesForAlert(
  devices: AdminDeviceRow[],
  targetRoles: string[] | null | undefined
): AdminDeviceRow[] {
  const roles = targetRoles ?? ['super_admin'];
  return devices.filter(d => d.admin !== null && roles.includes(d.admin.role));
}
