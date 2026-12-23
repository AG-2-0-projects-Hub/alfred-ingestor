import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_theme.dart';

/// Temporary heading of the Chats, Properties and Profile tabs (R0).
class TabTitle extends StatelessWidget {
  final String text;
  const TabTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Semantics(
          container: true, // its own node: else a button beside it swallows the heading
          header: true,
          child: Text(
            text,
            style: GoogleFonts.marcellus(
                fontSize: 28, height: 1.15, color: context.palette.textPrimary),
          ),
        ),
      );
}
