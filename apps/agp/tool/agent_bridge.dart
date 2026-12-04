// Packaged as a separate native executable on Linux and Windows. CLI clients
// speak MCP over stdio; Duo owns the archive, tool calls, and citation handles.
import 'dart:convert';
import 'dart:io';

import 'package:mcp_dart/mcp_dart.dart';

Future<void> main() async {
  final port = int.parse(Platform.environment['DUO_AGENT_PORT']!);
  final token = Platform.environment['DUO_AGENT_TOKEN']!;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  Future<Object?> request(String path, [Object? body]) async {
    final req = await client.openUrl(
      body == null ? 'GET' : 'POST',
      Uri.http('127.0.0.1:$port', path),
    );
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close();
    if (res.statusCode != 200) {
      throw StateError('This Duo turn is no longer available.');
    }
    return jsonDecode(await res.transform(utf8.decoder).join());
  }

  final server = McpServer(const Implementation(name: 'duo', version: '1.0'));
  final tools = await request('/tools') as List;
  for (final tool in tools.cast<Map<String, dynamic>>()) {
    final name = tool['name'] as String;
    server.registerTool(
      name,
      description: tool['description'] as String,
      annotations: const ToolAnnotations(
        readOnlyHint: true,
        destructiveHint: false,
        openWorldHint: false,
      ),
      inputSchema: JsonSchema.fromJson(
        tool['inputSchema'] as Map<String, dynamic>,
      ) as JsonObject,
      callback: (args, extra) async => CallToolResult.fromContent([
        TextContent(
          text: jsonEncode(
            await request('/call', {'name': name, 'arguments': args}),
          ),
        ),
      ]),
    );
  }
  await server.connect(StdioServerTransport());
}
