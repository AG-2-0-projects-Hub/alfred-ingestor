/// How a stored file is opened: a photo or a text inside the app, a PDF or a
/// recording in a new tab, anything a browser can't show as a download.
enum FileKind { photo, text, tab, download }

FileKind fileKind(String name) =>
    switch (name.toLowerCase().split('.').last) {
      'jpg' || 'jpeg' || 'png' || 'webp' || 'gif' => FileKind.photo,
      // Stored without a charset: in a browser tab, accents come out garbled.
      'txt' || 'md' || 'json' => FileKind.text,
      'pdf' || 'mp3' || 'wav' || 'ogg' || 'm4a' || 'aac' || 'webm' => FileKind.tab,
      // HEIC, Word, Excel, CSV and whatever we don't know.
      _ => FileKind.download,
    };
