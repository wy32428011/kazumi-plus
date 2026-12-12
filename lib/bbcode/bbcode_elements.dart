class BBCodeText {
  String text;

  bool bold;
  bool italic;
  bool underline;
  bool strikeThrough;
  bool masked;
  bool quoted;
  bool code;

  int size;
  String? color;
  String? link;

  BBCodeText({
    required this.text,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikeThrough = false,
    this.masked = false,
    this.quoted = false,
    this.code = false,
    this.size = 14,
    this.color,
    this.link,
  });
}

class BBCodeBgm {
  final int id;

  const BBCodeBgm({required this.id});
}

class BBCodeMusume {
  final int id;

  const BBCodeMusume({required this.id});
}

class BBCodeSticker {
  final int id;

  const BBCodeSticker({required this.id});
}

class BBCodeImg {
  final String imageUrl;

  const BBCodeImg({required this.imageUrl});
}
