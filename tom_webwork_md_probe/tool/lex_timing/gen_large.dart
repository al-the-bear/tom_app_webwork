// Writes the probe's large SOM document (`largeSomDocument()`) to the file
// named on the command line.
import 'dart:io';

import 'package:tom_webwork_md_probe/src/fixtures.dart';

void main(List<String> args) =>
    File(args.single).writeAsStringSync(largeSomDocument());
