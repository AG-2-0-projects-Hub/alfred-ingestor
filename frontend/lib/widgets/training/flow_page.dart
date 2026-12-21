import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_theme.dart';
import '../shell_glass.dart';

/// The page of the add-a-home and update flows (restyle R8): a top row, one
/// scrolling column, and an optional footer with the one gold button. The
/// footer is pinned under the scroll when the height allows (>= 420 px, the
/// same rule as AppWindow), otherwise it scrolls with the content, so a phone
/// on its side is never left with a sliver of form.
class FlowPage extends StatelessWidget {
  final Widget topBar;
  final Widget body;
  final Widget? footer;
  final ScrollController? controller;
  final double maxWidth;

  const FlowPage({
    super.key,
    required this.topBar,
    required this.body,
    this.footer,
    this.controller,
    this.maxWidth = 640,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: LayoutBuilder(builder: (context, c) {
        final pin = footer != null && c.maxHeight >= 420;
        return Column(
          children: [
            topBar,
            Expanded(
              child: SingleChildScrollView(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        body,
                        if (footer != null && !pin) ...[
                          const SizedBox(height: 24),
                          footer!,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (pin)
              ShellGlass(
                solid: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: footer,
                    ),
                  ),
                ),
              ),
          ],
        );
      }),
    );
  }
}

/// The row at the top of a flow page: something on the left (Cancel or Back),
/// something quiet on the right.
class FlowTopBar extends StatelessWidget {
  final Widget? leading;
  final Widget? trailing;
  const FlowTopBar({super.key, this.leading, this.trailing});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              if (leading != null) leading!,
              const Spacer(),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      );
}

/// A page title with its one quiet line (Marcellus, like every window title).
class FlowTitle extends StatelessWidget {
  final String title;
  final String? quiet;
  const FlowTitle({super.key, required this.title, this.quiet});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          container: true,
          header: true,
          child: Text(title,
              style: GoogleFonts.marcellus(
                  fontSize: 28, height: 1.15, color: p.textPrimary)),
        ),
        if (quiet != null) ...[
          const SizedBox(height: 6),
          Text(quiet!,
              style: GoogleFonts.manrope(
                  fontSize: 14, height: 1.4, color: p.textSecondary)),
        ],
      ],
    );
  }
}
