import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bbcode/bbcode_elements.dart';
import 'package:kazumi/bbcode/bbcode_parser.dart';
import 'package:kazumi/bean/widget/image_preview.dart';
import 'package:url_launcher/url_launcher.dart';

class BBCodeWidget extends StatefulWidget {
  const BBCodeWidget({
    super.key,
    required this.bbcode,
    this.textScaler = TextScaler.noScaling,
  });

  final String bbcode;
  final TextScaler textScaler;

  @override
  State<StatefulWidget> createState() => _BBCodeWidgetState();
}

class _BBCodeWidgetState extends State<BBCodeWidget> {
  bool _isVisible = false;
  late List<Object> _parsedElements;
  late List<String> _imageUrls;
  final List<TapGestureRecognizer> _recognizers = [];

  static const Set<String> _allowedLaunchSchemes = {
    'http',
    'https',
    'mailto',
    'bgm',
    'bangumi',
  };

  @override
  void initState() {
    super.initState();
    _reparse();
  }

  @override
  void didUpdateWidget(covariant BBCodeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bbcode != widget.bbcode) {
      _isVisible = false;
      _reparse();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _reparse() {
    try {
      _parsedElements = BBCodeParserEngine.parse(widget.bbcode);
    } catch (_) {
      _parsedElements = [BBCodeText(text: widget.bbcode)];
    }
    _imageUrls = _parsedElements
        .whereType<BBCodeImg>()
        .map((e) => e.imageUrl)
        .toList(growable: false);
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  static Future<void> _safeLaunchLink(String rawLink) async {
    final trimmed = rawLink.trim();
    if (trimmed.isEmpty) return;
    Uri? uri = Uri.tryParse(trimmed);
    if (uri == null) return;
    if (!uri.hasScheme) {
      if (trimmed.startsWith('/')) {
        uri = Uri.tryParse('https://bangumi.tv$trimmed');
      } else if (trimmed.startsWith('www.') ||
          trimmed.startsWith('bgm.tv') ||
          trimmed.startsWith('bangumi.tv')) {
        uri = Uri.tryParse('https://$trimmed');
      } else {
        return;
      }
    }
    if (uri == null ||
        !_allowedLaunchSchemes.contains(uri.scheme.toLowerCase())) {
      return;
    }
    try {
      await launchUrl(uri);
    } catch (_) {
      // 无外部浏览器或单元测试环境下静默降级，绝不抛出未捕获异常。
    }
  }

  Color? _parseColor(String rawColor) {
    final trimmed = rawColor.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('#')) {
      var hex = trimmed.substring(1);
      if (hex.length == 3) {
        hex = 'FF${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
      } else if (hex.length == 4) {
        hex = '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}${hex[3]}${hex[3]}';
      } else if (hex.length == 6) {
        hex = 'FF$hex';
      }
      if (hex.length == 8) {
        final value = int.tryParse(hex, radix: 16);
        if (value != null) {
          return Color(value);
        }
      }
      return null;
    }

    final lower = trimmed.toLowerCase();
    if (lower.startsWith('rgb(') && lower.endsWith(')')) {
      final parts = lower.substring(4, lower.length - 1).split(',');
      if (parts.length == 3) {
        final r = int.tryParse(parts[0].trim());
        final g = int.tryParse(parts[1].trim());
        final b = int.tryParse(parts[2].trim());
        if (r != null && g != null && b != null) {
          return Color.fromARGB(
            255,
            r.clamp(0, 255),
            g.clamp(0, 255),
            b.clamp(0, 255),
          );
        }
      }
      return null;
    }

    return switch (lower) {
      'red' => Colors.red,
      'blue' => Colors.blue,
      'orange' => Colors.orange,
      'green' => Colors.green,
      'grey' || 'gray' => Colors.grey,
      'black' => Colors.black,
      'white' => Colors.white,
      'yellow' => Colors.yellow,
      'purple' || 'violet' => Colors.purple,
      'pink' || 'fuchsia' || 'magenta' => Colors.pink,
      'cyan' || 'aqua' => Colors.cyan,
      'teal' => Colors.teal,
      'brown' || 'maroon' => Colors.brown,
      'amber' || 'gold' => Colors.amber,
      'indigo' || 'navy' => Colors.indigo,
      _ => null,
    };
  }

  static String _bgmSmileUrl(int id) {
    if (id == 11 || id == 23) {
      return 'https://bangumi.tv/img/smiles/bgm/$id.gif';
    }
    if (id < 24) {
      return 'https://bangumi.tv/img/smiles/bgm/$id.png';
    }
    if (id < 33) {
      return 'https://bangumi.tv/img/smiles/tv/0${id - 23}.gif';
    }
    return 'https://bangumi.tv/img/smiles/tv/${id - 23}.gif';
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    var imageIndex = 0;

    return Wrap(
      children: [
        RichText(
          textScaler: widget.textScaler,
          text: TextSpan(
            style: DefaultTextStyle.of(context).style,
            children: _parsedElements.map((e) {
              if (e is BBCodeText) {
                final hasLink = e.link != null && e.link!.trim().isNotEmpty;
                final Color? textColor = (!_isVisible && e.masked)
                    ? Colors.transparent
                    : hasLink
                    ? Colors.blue
                    : e.quoted
                    ? Theme.of(context).colorScheme.outline
                    : (e.color != null)
                    ? _parseColor(e.color!)
                    : null;

                TapGestureRecognizer? recognizer;
                if (hasLink || e.masked) {
                  recognizer = TapGestureRecognizer()
                    ..onTap = () {
                      if ((!e.masked || _isVisible) && hasLink) {
                        unawaited(_safeLaunchLink(e.link!));
                      } else if (e.masked) {
                        setState(() {
                          _isVisible = !_isVisible;
                        });
                      }
                    };
                  _recognizers.add(recognizer);
                }

                final safeFontSize = e.size
                    .clamp(
                      BBCodeParserEngine.minFontSize,
                      BBCodeParserEngine.maxFontSize,
                    )
                    .toDouble();

                return TextSpan(
                  text: e.text,
                  mouseCursor: (hasLink || e.masked)
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.text,
                  recognizer: recognizer,
                  style: TextStyle(
                    fontWeight: e.bold ? FontWeight.bold : null,
                    fontStyle: e.italic ? FontStyle.italic : null,
                    decoration: TextDecoration.combine([
                      if (e.underline || hasLink) TextDecoration.underline,
                      if (e.strikeThrough) TextDecoration.lineThrough,
                    ]),
                    decorationColor: textColor,
                    fontSize: safeFontSize,
                    color: textColor,
                    backgroundColor: (!_isVisible && e.masked)
                        ? const Color(0xFF555555)
                        : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                );
              } else if (e is BBCodeImg) {
                final currentIndex = imageIndex++;
                final heroTag = ImageViewer.heroTagFor(
                  e.imageUrl,
                  currentIndex,
                );
                return WidgetSpan(
                  child: GestureDetector(
                    onTap: () => ImageViewer.show(
                      context,
                      imageUrls: _imageUrls,
                      initialIndex: currentIndex,
                      heroTag: heroTag,
                    ),
                    child: Hero(
                      tag: heroTag,
                      child: CachedNetworkImage(
                        imageUrl: e.imageUrl,
                        placeholder: (context, url) =>
                            const SizedBox(width: 1, height: 1),
                        errorWidget: (context, error, stackTrace) {
                          return const Text('.');
                        },
                      ),
                    ),
                  ),
                );
              } else if (e is BBCodeBgm) {
                return WidgetSpan(
                  child: CachedNetworkImage(
                    imageUrl: _bgmSmileUrl(e.id),
                    placeholder: (context, url) =>
                        const SizedBox(width: 1, height: 1),
                    errorWidget: (context, error, stackTrace) {
                      return const Text('.');
                    },
                  ),
                );
              } else if (e is BBCodeMusume) {
                return WidgetSpan(
                  child: CachedNetworkImage(
                    imageUrl:
                        'https://lain.bgm.tv/img/smiles/musume/musume_${e.id}.gif',
                    placeholder: (context, url) =>
                        const SizedBox(width: 1, height: 1),
                    errorWidget: (context, error, stackTrace) {
                      return const Text('.');
                    },
                    width: 50,
                    height: 50,
                  ),
                );
              } else if (e is BBCodeSticker) {
                return WidgetSpan(
                  child: CachedNetworkImage(
                    imageUrl: 'https://bangumi.tv/img/smiles/${e.id}.gif',
                    placeholder: (context, url) =>
                        const SizedBox(width: 1, height: 1),
                    errorWidget: (context, error, stackTrace) {
                      return const Text('.');
                    },
                  ),
                );
              } else if (e is Icon) {
                return WidgetSpan(
                  child: Icon(
                    e.icon,
                    color: Theme.of(context).colorScheme.outline,
                    size: 16,
                  ),
                );
              } else {
                return const TextSpan(text: '');
              }
            }).toList(),
          ),
        ),
      ],
    );
  }
}
