import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/poster_request.dart';
import '../../providers/back_office_provider.dart';
import '../../providers/theme_provider.dart';
import '../../scanner/scan_release_controller.dart' show kPullNoBadgeMessage;
import '../../theme/app_theme.dart';
import '../../widgets/delivered_log_row.dart';
import '../../widgets/search_bar_widget.dart';

/// Whether the fulfilled record [record] matches the Delivered log search [query].
///
/// Case-insensitive substring match on the poster number, the badge text
/// (shortened to one line, as the row shows it), the poster title and the order
/// ID. Null fields never match, and neither does the fixed PULL text
/// ([kPullNoBadgeMessage]): it is not a recipient, and would otherwise match
/// every PULL row for a short query. The query is trimmed; an empty query
/// matches every record.
bool fulfilledRecordMatches(PosterRequest record, String query) {
  final String needle = query.trim().toLowerCase();
  if (needle.isEmpty) return true;
  final String? badge = record.releasedToBadge;
  final List<String?> fields = <String?>[
    record.posterNumber,
    badge == null || badge == kPullNoBadgeMessage ? null : toOneLine(badge),
    record.posterTitle,
    record.orderId,
  ];
  return fields.any((String? field) => field != null && field.toLowerCase().contains(needle));
}

/// The Clear All confirmation text, naming both the delivered records and the
/// review list, with their counts.
String clearAllConfirmationMessage(int recordCount, int reviewCount) {
  final List<String> parts = <String>[
    if (recordCount > 0) 'all $recordCount delivered record(s)',
    if (reviewCount > 0) 'the $reviewCount item(s) on the review list',
  ];
  final StringBuffer message = StringBuffer('This will permanently delete ${parts.join(' and ')}.');
  if (recordCount == 0) message.write(' The delivered log is already empty.');
  if (reviewCount == 0) message.write(' The review list is already empty.');
  message.write('\n\nThis action cannot be undone.');
  return message.toString();
}

/// Back Office - Delivered Log Screen (Tab 2)
///
/// Purpose: Complete audit trail of all fulfilled (released) requests
///
/// Key Features:
/// - Searchable list of all fulfilled posters: poster number, badge text,
///   title and order ID ([fulfilledRecordMatches])
/// - Sorted alphabetically/numerically by poster number
/// - Each row ([DeliveredLogRow]) shows poster number, Sent and Pulled times,
///   who received the poster and the order and title where known
/// - Clear All wipes the delivered records and the review list together
/// - Real-time updates from provider
class FulfilledLogScreen extends StatefulWidget {
  const FulfilledLogScreen({super.key});

  @override
  State<FulfilledLogScreen> createState() => _FulfilledLogScreenState();
}

class _FulfilledLogScreenState extends State<FulfilledLogScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Filter and sort requests based on search query
  List<PosterRequest> _filterAndSortRequests(List<PosterRequest> allRequests) {
    final List<PosterRequest> filtered = allRequests
        .where((PosterRequest request) => fulfilledRecordMatches(request, _searchQuery))
        .toList();

    // Sort alphabetically/numerically by poster number
    filtered.sort((a, b) => a.posterNumber.compareTo(b.posterNumber));
    return filtered;
  }

  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query;
    });
  }

  /// Show confirmation dialog before clearing the delivered log and review list
  ///
  /// Offered while either holds something; only when both are empty does it
  /// say there is nothing to clear.
  void _showClearAllConfirmation(BackOfficeProvider provider) {
    final int recordCount = provider.getFulfilledCount();
    final int reviewCount = provider.reviewCount;

    if (recordCount == 0 && reviewCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nothing to clear: no delivered records or review items'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Clear delivered log and review list?'),
          content: Text(clearAllConfirmationMessage(recordCount, reviewCount)),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // Close dialog
              },
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () async {
                Navigator.of(context).pop(); // Close dialog
                await _clearAllFulfilledRequests(provider);
              },
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              child: const Text('Clear All'),
            ),
          ],
        );
      },
    );
  }

  /// Clear all fulfilled requests using provider
  Future<void> _clearAllFulfilledRequests(BackOfficeProvider provider) async {
    final success = await provider.clearAllFulfilledRequests();

    if (!mounted) return;

    if (success) {
      // Show success message
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Delivered log and review list cleared'),
          backgroundColor: Theme.of(context).colorScheme.success,
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      // Show error message
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Error clearing the delivered log and review list'),
          backgroundColor: Theme.of(context).colorScheme.error,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  /// Show theme selection dialog
  void _showThemeDialog(ThemeProvider themeProvider) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Choose Theme'),
          content: RadioGroup<ThemeMode>(
            groupValue: themeProvider.themeMode,
            onChanged: (ThemeMode? value) {
              if (value != null) {
                themeProvider.setThemeMode(value);
                Navigator.of(context).pop();
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildThemeOption(themeProvider, ThemeMode.light, Icons.light_mode),
                _buildThemeOption(themeProvider, ThemeMode.dark, Icons.dark_mode),
                _buildThemeOption(themeProvider, ThemeMode.system, Icons.settings_suggest),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  /// Build individual theme option radio button
  ///
  /// Selection is handled by the enclosing [RadioGroup] in the theme dialog.
  Widget _buildThemeOption(ThemeProvider themeProvider, ThemeMode mode, IconData icon) {
    final isSelected = themeProvider.isThemeModeActive(mode);
    final displayName = themeProvider.getThemeDisplayName(mode);

    return RadioListTile<ThemeMode>(
      title: Row(children: [Icon(icon, size: 20), const SizedBox(width: 8), Text(displayName)]),
      value: mode,
      selected: isSelected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Consumer2<BackOfficeProvider, ThemeProvider>(
      builder: (context, backOfficeProvider, themeProvider, child) {
        // Get all fulfilled requests from provider
        final allRequests = backOfficeProvider.getFulfilledRequests();

        // Filter and sort based on search query
        final filteredRequests = _filterAndSortRequests(allRequests);

        return Scaffold(
          backgroundColor: colorScheme.surface, // Pure white (light) / Near black (dark) - per spec
          appBar: AppBar(
            backgroundColor: colorScheme.surface,
            elevation: 0,
            title: Text('FULFILLED LOG', style: textTheme.headlineSmall),
            actions: [
              PopupMenuButton<String>(
                icon: const Icon(Icons.settings),
                onSelected: (value) {
                  if (value == 'clear_all') {
                    _showClearAllConfirmation(backOfficeProvider);
                  } else if (value == 'theme') {
                    _showThemeDialog(themeProvider);
                  }
                },
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem<String>(
                    value: 'clear_all',
                    child: Row(
                      children: [
                        Icon(Icons.delete_sweep, size: 20),
                        SizedBox(width: 8),
                        Text('Clear All'),
                      ],
                    ),
                  ),
                  const PopupMenuItem<String>(
                    value: 'theme',
                    child: Row(
                      children: [Icon(Icons.palette, size: 20), SizedBox(width: 8), Text('Theme')],
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Search bar
                SearchBarWidget(
                  hintText: 'Search poster #, badge, title, order',
                  controller: _searchController,
                  onChanged: _onSearchChanged,
                ),

                // Sort indicator
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                  child: Text(
                    '--- Sorted A-Z ---',
                    style: textTheme.bodySmall?.copyWith(color: colorScheme.neutral),
                    textAlign: TextAlign.center,
                  ),
                ),

                // List of fulfilled requests
                Expanded(
                  child: filteredRequests.isEmpty
                      ? _buildEmptyState(textTheme, colorScheme)
                      : ListView.builder(
                          itemCount: filteredRequests.length,
                          itemBuilder: (context, index) {
                            return DeliveredLogRow(request: filteredRequests[index]);
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Build empty state when no results
  Widget _buildEmptyState(TextTheme textTheme, ColorScheme colorScheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_off, size: 64, color: colorScheme.neutral.withValues(alpha: 0.5)),
            const SizedBox(height: 16),
            Text(
              _searchQuery.isEmpty
                  ? 'No fulfilled posters yet'
                  : 'No results found for "$_searchQuery"',
              style: textTheme.titleMedium?.copyWith(color: colorScheme.neutral),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
