@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() {
  const revision = '2025-11-25';
  const resource = (
    uri: 'tentura://test/a',
    name: 'Test guide',
    mimeType: 'text/plain',
    text: 'Start with the guide.',
  );
  const prompt = (
    name: 'test_prompt',
    title: 'Summarize your next steps',
    text: 'Summarize the three next steps.',
  );

  return McpPgFixture.register(
    'resources_prompts',
    (fixture) {
      test('lists registered resource metadata', () async {
        final harness = fixture();
        final response = await harness.probe.post(
          'resources/list',
          token: (await harness.issue()).access,
          revision: revision,
        );
        expect(
          requireResult(response)['resources'],
          anyElement(
            allOf(
              containsPair('uri', resource.uri),
              containsPair('name', resource.name),
              containsPair('mimeType', resource.mimeType),
            ),
          ),
        );
      });

      test('reads the text at a registered resource URI', () async {
        final harness = fixture();
        final response = await harness.probe.post(
          'resources/read',
          token: (await harness.issue()).access,
          revision: revision,
          params: {'uri': resource.uri},
        );
        final contents = requireResult(response)['contents'];
        expect(contents, isA<List<Object?>>());
        final items = contents! as List<Object?>;
        expect(items, isNotEmpty);
        expect(items.first, containsPair('uri', resource.uri));
        expect(items.first, containsPair('text', resource.text));
      });

      test('returns resource not found for an unregistered URI', () async {
        final harness = fixture();
        final response = await harness.probe.post(
          'resources/read',
          token: (await harness.issue()).access,
          revision: revision,
          params: const {'uri': 'tentura://test/missing'},
        );
        expectMcpError(response, -32002);
      });

      test('lists registered prompt names and titles', () async {
        final harness = fixture();
        final response = await harness.probe.post(
          'prompts/list',
          token: (await harness.issue()).access,
          revision: revision,
        );
        expect(
          requireResult(response)['prompts'],
          anyElement(
            allOf(
              containsPair('name', prompt.name),
              containsPair('title', prompt.title),
            ),
          ),
        );
      });

      test('gets the registered prompt text in a message', () async {
        final harness = fixture();
        final response = await harness.probe.post(
          'prompts/get',
          token: (await harness.issue()).access,
          revision: revision,
          params: {'name': prompt.name},
        );
        expect(
          requireResult(response)['messages'],
          anyElement(
            containsPair(
              'content',
              allOf(
                containsPair('type', 'text'),
                containsPair('text', prompt.text),
              ),
            ),
          ),
        );
      });

      test('returns invalid params for an unregistered prompt name', () async {
        final harness = fixture();
        final response = await harness.probe.post(
          'prompts/get',
          token: (await harness.issue()).access,
          revision: revision,
          params: const {'name': 'missing_prompt'},
        );
        expectMcpError(response, -32602);
      });
    },
    requestContext: mcpRegistryContext(
      resources: [resource],
      prompts: [prompt],
    ),
  );
}
