import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../widgets/dashboard_parts.dart';
import '../../widgets/property_grid.dart';
import 'tab_title.dart';

/// Properties, for now (R0): today's card grid with every action, so nothing
/// is lost when R1 changes Home.
class PropertiesTab extends StatelessWidget {
  final DashboardData data;
  const PropertiesTab({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return LoadGate(
      data: data,
      builder: () => RefreshIndicator(
        color: context.palette.primary,
        onRefresh: data.loadProperties,
        child: data.properties.isEmpty
            ? DashboardEmpty(data: data)
            : Column(
                children: [
                  SizedBox(height: pad.top),
                  TabTitle(AppLocalizations.of(context).shellNavProperties),
                  Expanded(
                    child: PropertyGrid(
                      data: data,
                      topInset: 8,
                      bottomInset: pad.bottom < 32 ? 32 : pad.bottom,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
