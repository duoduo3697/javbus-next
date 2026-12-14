/// Presentation identity only; station IDs still own details and writes.
String normalizeMovieCode(String value) => value
    .trim()
    .toUpperCase()
    .replaceFirst(RegExp(r'^FC2[-_\s]*(?:PPV[-_\s]*)?(?=\d)'), 'FC2-');
