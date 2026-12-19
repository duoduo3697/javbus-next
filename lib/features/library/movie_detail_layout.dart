import 'package:material_ui/material_ui.dart';

/// Match the shared ItemGrid inset without changing its density/width metrics.
const movieDetailInset = 16.0;

class MovieDetailInset extends StatelessWidget {
  const MovieDetailInset({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: movieDetailInset),
    child: SizedBox(width: double.infinity, child: child),
  );
}

class MovieDetailHeading extends StatelessWidget {
  const MovieDetailHeading(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
  );
}
