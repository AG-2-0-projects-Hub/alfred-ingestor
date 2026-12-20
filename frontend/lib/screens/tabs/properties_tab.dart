import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../../state/dashboard_data.dart';
import '../../theme/app_theme.dart';
import '../../widgets/alfred_writing.dart';
import '../../widgets/dashboard_parts.dart';
import '../../widgets/property_row.dart';
import 'tab_title.dart';

/// Properties (restyle R3): every home as one row with its state and the action
/// that moves it forward; one column on phones, two when there is room.
class PropertiesTab extends StatelessWidget {
  final DashboardData data;
  const PropertiesTab({super.key, required this.data});

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final side = wide ? 32.0 : 16.0;
    return LoadGate(
      data: data,
      builder: () => RefreshIndicator(
        color: context.palette.primary,
        onRefresh: data.loadProperties,
        child: data.properties.isEmpty
            ? DashboardEmpty(data: data)
            : LayoutBuilder(builder: (context, box) {
                final cols = box.maxWidth - side * 2 >= 640 ? 2 : 1;
                // Rebuilds when Sebastian starts or stops writing, so a row
                // can turn green and back.
                return ValueListenableBuilder<Map<String, ConvActivity>>(
                  valueListenable: AlfredActivity.instance,
                  builder: (context, _, __) => ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(side, pad.top, side,
                        pad.bottom < 32 ? 32 : pad.bottom),
                    itemCount: 1 + (data.properties.length / cols).ceil(),
                    itemBuilder: (context, i) => i == 0
                        ? _header(context, wide)
                        : Padding(
                            padding: const EdgeInsets.only(top: _gap),
                            child: _line((i - 1) * cols, cols),
                          ),
                  ),
                );
              }),
      ),
    );
  }

  Widget _header(BuildContext context, bool wide) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      // The desktop bell sits in the top-right corner.
      padding: EdgeInsets.only(right: wide ? 56 : 0),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          TabTitle(l10n.shellNavProperties),
          TextButton(
            onPressed: data.openAddProperty,
            style: TextButton.styleFrom(
                foregroundColor: context.palette.skins.chipInk,
                minimumSize: const Size(44, 44),
                visualDensity: VisualDensity.standard),
            child: Text(l10n.homeAddPropertyPlus),
          ),
        ],
      ),
    );
  }

  /// The homes starting at [from]: one, or two side by side at equal height.
  Widget _line(int from, int cols) {
    Widget row(int i) {
      final home = data.properties[i];
      return PropertyRow(
          key: ValueKey(home['id']), data: data, property: home);
    }

    if (cols == 1) return row(from);
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: row(from)),
        const SizedBox(width: _gap),
        Expanded(
          child: from + 1 < data.properties.length
              ? row(from + 1)
              : const SizedBox.shrink(),
        ),
      ]),
    );
  }
}
