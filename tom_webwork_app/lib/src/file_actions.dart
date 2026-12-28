/// The desktop root's file actions: `tom_webwork_desktop`'s
/// [WebworkFileActions] over the platform's file dialogs, its dialog titles in
/// this application's texts.
library;

import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'texts.dart';

/// This application's own texts.
TomTexts get _texts => webworkAppTexts();

/// The desktop's [WebworkFileActions] for [app]: the platform's file dialogs
/// unless a test gives [pickers].
WebworkFileActions webworkDesktopFileActions(
  WebworkAppState app, {
  WebworkHostFiles pickers = const WebworkNativeFilePickers(),
  TomLocationRegistry? locations,
  TomLocationForgetting Function(TomLocationRegistry locations)? forgetting,
}) => WebworkFileActions(
  app,
  pickers: pickers,
  newDocumentTitle: () => _texts.text('files.newDocumentTitleText.label'),
  saveAsTitle: () => _texts.text('files.saveAsTitleText.label'),
  locations: locations,
  forgetting: forgetting,
);
