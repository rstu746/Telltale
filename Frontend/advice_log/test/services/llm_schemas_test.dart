import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where [schema] has an object with free keys: "additionalProperties" set
/// to anything but false. The on-device constrained decoder refuses those
/// ("additionalProperties" may only be false), so the call fails at once.
List<String> freeKeyedObjects(Object? schema, [String at = '']) {
  final out = <String>[];
  if (schema is Map) {
    if (schema.containsKey('additionalProperties') &&
        schema['additionalProperties'] != false) {
      out.add('$at/additionalProperties');
    }
    // An object with no listed properties is free-keyed too.
    if (schema['type'] == 'object' && schema['properties'] is! Map) {
      out.add(at.isEmpty ? '/' : at);
    }
    for (final e in schema.entries) {
      out.addAll(freeKeyedObjects(e.value, '$at/${e.key}'));
    }
  } else if (schema is List) {
    for (var i = 0; i < schema.length; i++) {
      out.addAll(freeKeyedObjects(schema[i], '$at/$i'));
    }
  }
  return out;
}

void main() {
  test('the helper finds a free-keyed object', () {
    expect(
      freeKeyedObjects({
        'type': 'object',
        'properties': {
          'chips': {
            'type': 'object',
            'additionalProperties': {'type': 'string'},
          },
        },
      }),
      ['/properties/chips/additionalProperties', '/properties/chips'],
    );
  });

  test('every schema the app hands json() has no free-keyed object', () {
    final schemas = <String, Map<String, dynamic>>{
      'pattern reader': PatternReader.schema,
      'pattern reader, one complaint': PatternReader.complaintSchema,
      'thing reader': ThingReader.schema,
      'classify': AssistantService.classificationSchema,
      'detail pick': SymptomDetails.pickSchema(
        ids: const ['headache/where', 'headache/feel'],
        contextKeys: const {'headache', 'body:knee'},
        chipIds: SymptomDetails.contextQuestion.options,
      ),
      'detail pick, chips only': SymptomDetails.pickSchema(
        ids: const [],
        contextKeys: const {'headache'},
        chipIds: SymptomDetails.contextQuestion.options,
      ),
    };
    for (final e in schemas.entries) {
      expect(freeKeyedObjects(e.value), isEmpty, reason: e.key);
    }
  });

  test('the detail pick offers only the vetted ids', () {
    final s = SymptomDetails.pickSchema(
      ids: const ['headache/where'],
      contextKeys: const {'headache'},
      chipIds: const ['screen', 'heat'],
    );
    final props = s['properties'] as Map;
    expect((props['ask'] as Map)['items'], {
      'type': 'string',
      'enum': ['headache/where'],
    });
    final chip = (props['chips'] as Map)['items'] as Map;
    final chipProps = chip['properties'] as Map;
    expect((chipProps['complaint'] as Map)['enum'], ['headache']);
    expect(((chipProps['activities'] as Map)['items'] as Map)['enum'], [
      'screen',
      'heat',
    ]);
  });
}
