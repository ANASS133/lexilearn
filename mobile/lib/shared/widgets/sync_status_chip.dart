import 'package:material_ui/material_ui.dart';

import '../../core/services/supabase_sync_service.dart';

class SyncStatusChip extends StatelessWidget {
  const SyncStatusChip({
    super.key,
    required this.status,
    this.onTap,
  });

  final CloudSyncState status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (IconData icon, Color color) = switch (status) {
      CloudSyncState.localOnly => (
          Icons.smartphone_rounded,
          scheme.onSurfaceVariant,
        ),
      CloudSyncState.connected => (
          Icons.cloud_done_rounded,
          scheme.secondary,
        ),
      CloudSyncState.syncing => (
          Icons.sync_rounded,
          scheme.primary,
        ),
      CloudSyncState.pendingChanges => (
          Icons.cloud_upload_rounded,
          scheme.tertiary,
        ),
      CloudSyncState.syncFailed => (
          Icons.cloud_off_rounded,
          scheme.error,
        ),
    };

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Text(
              status.label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
