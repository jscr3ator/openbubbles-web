import '../.runtime/lib/rust/api/api.dart' as api;
import '../host/server.dart' show Row;

const cloudEffects = {
  5: 'big',
  11: 'small',
  9: 'shake',
  8: 'nod',
  12: 'explode',
  4: 'ripple',
  6: 'bloom',
  10: 'jitter'
};
const textFlags = ['bold', 'italic', 'underline', 'strikethrough'];

List<String> nativeStyle(api.TextFormat format) {
  if (format is api.TextFormat_Effect) return [format.field0.name];
  final flags = (format as api.TextFormat_Flags).field0;
  return [
    if (flags.bold) 'bold',
    if (flags.italic) 'italic',
    if (flags.underline) 'underline',
    if (flags.strikethrough) 'strikethrough'
  ];
}

api.MessageParts formatText(String text, List<Row> spans) {
  final pieces = <api.IndexedMessagePart>[];
  void append(String part, List<String> styles) {
    if (part.isEmpty) return;
    final effect =
        api.TextEffect.values.where((e) => styles.contains(e.name)).firstOrNull;
    final format = effect == null
        ? api.TextFormat.flags(api.TextFlags(
            bold: styles.contains('bold'),
            italic: styles.contains('italic'),
            underline: styles.contains('underline'),
            strikethrough: styles.contains('strikethrough')))
        : api.TextFormat.effect(effect);
    pieces.add(api.IndexedMessagePart(
        idx: 0, part_: api.MessagePart.text(part, format)));
  }

  var offset = 0;
  for (final span in spans) {
    final start = span['start'] as int, end = span['end'] as int;
    append(text.substring(offset, start), []);
    append(
        text.substring(start, end), List<String>.from(span['styles'] as List));
    offset = end;
  }
  append(text.substring(offset), []);
  return api.MessageParts(field0: pieces);
}

List<Row> nativeRuns(String id, api.MessageParts parts) {
  final runs = <Row>[];
  var attachments = 0;
  for (var i = 0; i < parts.field0.length; i++) {
    final part = parts.field0[i], idx = part.idx ?? attachments;
    switch (part.part_) {
      case api.MessagePart_Text(:final field0, :final field1):
        runs.add({'part': idx, 'text': field0, 'styles': nativeStyle(field1)});
      case api.MessagePart_Mention(:final field1):
        runs.add({'part': idx, 'text': field1});
      case api.MessagePart_Attachment(:final field0):
        runs.add({'part': idx, 'file': 'live/$id/$i', 'name': field0.name});
        attachments++;
      case api.MessagePart_Object(:final field0):
        if (field0.isNotEmpty) runs.add({'part': idx, 'text': field0});
    }
  }
  return runs;
}

List<Row> cloudRuns(api.NSAttributedString body) {
  final runs = <Row>[];
  var offset = 0, defaultPart = 0;
  for (final range in body.ranges) {
    final length = range.$1, attrs = range.$2.field0;
    if (length < 0 || offset + length > body.text.length)
      throw const FormatException('Invalid attributed text range');
    int? number(String key) {
      final value = attrs[key];
      return value == null ? null : api.NSNumber.decode(val: value).field0;
    }

    final part = number('__kIMMessagePartAttributeName') ?? defaultPart;
    final file = attrs['__kIMFileTransferGUIDAttributeName'];
    final effect = cloudEffects[number('__kIMTextEffectAttributeName')];
    if (file != null) {
      runs.add({'part': part, 'file': api.NSString.decode(val: file).field0});
      defaultPart++;
    } else {
      runs.add({
        'part': part,
        'text': body.text.substring(offset, offset + length),
        'styles': [
          if (effect != null)
            effect
          else
            for (final flag in textFlags)
              if (number(
                      '__kIMText${flag[0].toUpperCase()}${flag.substring(1)}AttributeName') ==
                  1)
                flag
        ]
      });
    }
    offset += length;
  }
  if (offset < body.text.length)
    runs.add({'part': defaultPart, 'text': body.text.substring(offset)});
  return runs;
}

String runText(List<Row> runs) =>
    runs.map((r) => r['text'] ?? r['name'] ?? 'Attachment').join();
