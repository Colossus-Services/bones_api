#!/bin/bash

TEMPLATE_DIR="../bones_api_template"
TEMPLATE_TAR_GZ="./lib/src/template/bones_api_template.tar.gz"

if [ ! -d "$TEMPLATE_DIR" ]
then
    echo "Directory $TEMPLATE_DIR DOES NOT exists!"
    echo "Get it at GitHub!"
    exit 1
fi


if [ -f "$TEMPLATE_TAR_GZ" ]
then
    echo "Template file already exists: $TEMPLATE_TAR_GZ"
    echo "Remove it first:"
    echo ""
    echo "  rm $TEMPLATE_TAR_GZ"
    echo ""
    exit 1
fi

dart pub global activate project_template

dart run project_template prepare -d "$TEMPLATE_DIR" -o "$TEMPLATE_TAR_GZ" -r "^\.git" -r "\.DS_Store$" -r "^\w+\.iml$"

dart run - <<'DART'
import 'dart:convert';
import 'dart:io';

void main() {
  var bytes = File('./lib/src/template/bones_api_template.tar.gz').readAsBytesSync();
  var b64 = base64.encode(bytes);
  var lines = <String>[];
  for (var i = 0; i < b64.length; i += 76) {
    var end = i + 76 < b64.length ? i + 76 : b64.length;
    lines.add(b64.substring(i, end));
  }
  File('./lib/src/template/bones_api_template_data.dart').writeAsStringSync(
    "import 'dart:convert';\n"
    "import 'dart:typed_data';\n\n"
    "/// Package URI of the default `bones_api` project template archive.\n"
    "const String bonesApiTemplatePackageUri =\n"
    "    'package:bones_api/src/template/bones_api_template.tar.gz';\n\n"
    "final Uint8List _bonesApiTemplateTarGzBytes = base64.decode(\n"
    "  _bonesApiTemplateTarGzBase64.replaceAll(RegExp(r'\\s+'), ''),\n"
    ");\n\n"
    "/// Returns a copy of the embedded `bones_api_template.tar.gz` archive bytes.\n"
    "Uint8List get bonesApiTemplateTarGzBytes =>\n"
    "    Uint8List.fromList(_bonesApiTemplateTarGzBytes);\n\n"
    "const String _bonesApiTemplateTarGzBase64 = r'''\n"
    "${lines.join('\n')}\n"
    "''';\n",
  );
}
DART

dart format ./lib/src/template/bones_api_template_data.dart
