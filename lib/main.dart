import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  runApp(const ScanApp());
}

String two(int n) => n.toString().padLeft(2, '0');
String fmt(DateTime d) =>
    '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}.${two(d.minute)}';

// ---------------------------------------------------------------- model

class ScanDoc {
  ScanDoc({
    required this.id,
    required this.name,
    required this.created,
    List<String>? pages,
  }) : pages = pages ?? [];

  final String id;
  String name;
  final DateTime created;
  final List<String> pages; // file names inside the document folder

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'created': created.millisecondsSinceEpoch,
        'pages': pages,
      };

  factory ScanDoc.fromJson(Map<String, dynamic> j) => ScanDoc(
        id: j['id'] as String,
        name: j['name'] as String,
        created: DateTime.fromMillisecondsSinceEpoch(j['created'] as int),
        pages: List<String>.from(j['pages'] as List),
      );

  String pagePath(int i) => '${Store.root.path}/$id/${pages[i]}';
}

// ---------------------------------------------------------------- storage

class Store {
  static late Directory root;
  static final List<ScanDoc> docs = [];

  static Future<void> init() async {
    final base = await getApplicationDocumentsDirectory();
    root = Directory('${base.path}/scans');
    await root.create(recursive: true);
    final f = File('${root.path}/index.json');
    if (await f.exists()) {
      try {
        final list = jsonDecode(await f.readAsString()) as List;
        docs
          ..clear()
          ..addAll(
              list.map((e) => ScanDoc.fromJson(e as Map<String, dynamic>)));
      } catch (_) {
        // corrupted index: start empty
      }
    }
  }

  static Future<void> save() async {
    await File('${root.path}/index.json')
        .writeAsString(jsonEncode(docs.map((d) => d.toJson()).toList()));
  }

  /// Opens the Google document scanner (auto edge detection, crop, filters,
  /// multi-page, gallery import). Returns the scanned page image paths.
  static Future<List<String>> scan() async {
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormat: DocumentFormat.jpeg,
        mode: ScannerMode.full,
        pageLimit: 50,
        isGalleryImport: true,
      ),
    );
    try {
      final result = await scanner.scanDocument();
      final imgs = result.images ?? <String>[];
      return imgs
          .map((s) => s.startsWith('file://') ? Uri.parse(s).toFilePath() : s)
          .toList();
    } catch (_) {
      return []; // cancelled or failed
    } finally {
      scanner.close();
    }
  }

  static Future<void> addPages(ScanDoc d, List<String> sources) async {
    final dir = Directory('${root.path}/${d.id}');
    await dir.create(recursive: true);
    final ts = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < sources.length; i++) {
      final name = '${ts}_$i.jpg';
      await File(sources[i]).copy('${dir.path}/$name');
      d.pages.add(name);
    }
  }

  static Future<void> deletePage(ScanDoc d, int i) async {
    final f = File(d.pagePath(i));
    if (await f.exists()) await f.delete();
    d.pages.removeAt(i);
    await save();
  }

  static Future<void> deleteDoc(ScanDoc d) async {
    final dir = Directory('${root.path}/${d.id}');
    if (await dir.exists()) await dir.delete(recursive: true);
    docs.remove(d);
    await save();
  }

  static Future<File> buildPdf(ScanDoc d) async {
    final pdf = pw.Document();
    for (var i = 0; i < d.pages.length; i++) {
      final bytes = await File(d.pagePath(i)).readAsBytes();
      final img = pw.MemoryImage(bytes);
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Center(
            child: pw.Image(img, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }
    final tmp = await getTemporaryDirectory();
    final safe = d.name.replaceAll(RegExp(r'[^\w\- ]'), '_').trim();
    final out = File('${tmp.path}/${safe.isEmpty ? 'scan' : safe}.pdf');
    await out.writeAsBytes(await pdf.save());
    return out;
  }
}

// ---------------------------------------------------------------- app

class ScanApp extends StatelessWidget {
  const ScanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Doc Scanner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

// ---------------------------------------------------------------- home

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool busy = false;

  Future<void> newScan() async {
    final shots = await Store.scan();
    if (shots.isEmpty) return;
    setState(() => busy = true);
    final now = DateTime.now();
    final doc = ScanDoc(
      id: '${now.microsecondsSinceEpoch}',
      name: 'Scan ${fmt(now)}',
      created: now,
    );
    await Store.addPages(doc, shots);
    Store.docs.insert(0, doc);
    await Store.save();
    if (!mounted) return;
    setState(() => busy = false);
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DocPage(doc: doc)),
    );
    if (mounted) setState(() {});
  }

  Future<void> confirmDelete(ScanDoc d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this scan?'),
        content: Text(d.name),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      await Store.deleteDoc(d);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final docs = Store.docs;
    return Scaffold(
      appBar: AppBar(title: const Text('My Scans')),
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: docs.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'No scans yet.\nTap "Scan" to capture your first document.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: docs.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final d = docs[i];
                      return ListTile(
                        leading: SizedBox(
                          width: 48,
                          height: 64,
                          child: d.pages.isEmpty
                              ? const Icon(Icons.description_outlined)
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: Image.file(
                                    File(d.pagePath(0)),
                                    fit: BoxFit.cover,
                                    cacheWidth: 150,
                                  ),
                                ),
                        ),
                        title: Text(d.name),
                        subtitle: Text(
                            '${d.pages.length} page${d.pages.length == 1 ? '' : 's'}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => confirmDelete(d),
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => DocPage(doc: d)),
                          );
                          if (mounted) setState(() {});
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: busy ? null : newScan,
        icon: const Icon(Icons.document_scanner_outlined),
        label: const Text('Scan'),
      ),
    );
  }
}

// ---------------------------------------------------------------- document

class DocPage extends StatefulWidget {
  const DocPage({super.key, required this.doc});
  final ScanDoc doc;

  @override
  State<DocPage> createState() => _DocPageState();
}

class _DocPageState extends State<DocPage> {
  bool busy = false;
  ScanDoc get doc => widget.doc;

  void msg(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> addMore() async {
    final shots = await Store.scan();
    if (shots.isEmpty) return;
    setState(() => busy = true);
    await Store.addPages(doc, shots);
    await Store.save();
    if (mounted) setState(() => busy = false);
  }

  Future<void> rename() async {
    final c = TextEditingController(text: doc.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('OK')),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      doc.name = name;
      await Store.save();
      if (mounted) setState(() {});
    }
  }

  Future<void> sharePdf() async {
    setState(() => busy = true);
    try {
      final f = await Store.buildPdf(doc);
      await Share.shareXFiles(
        [XFile(f.path, mimeType: 'application/pdf')],
        subject: doc.name,
      );
    } catch (e) {
      msg('Could not share: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> savePdf() async {
    setState(() => busy = true);
    try {
      final f = await Store.buildPdf(doc);
      final bytes = await f.readAsBytes();
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Save PDF',
        fileName: '${doc.name}.pdf',
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        bytes: bytes,
      );
      if (saved != null) msg('PDF saved');
    } catch (e) {
      msg('Could not save: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> removePage(int i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete page ${i + 1}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      await Store.deletePage(doc, i);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = doc.pages.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(doc.name),
        actions: [
          IconButton(
              icon: const Icon(Icons.edit_outlined), onPressed: rename),
        ],
      ),
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: empty
                ? const Center(child: Text('No pages. Tap "Add pages".'))
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: doc.pages.length,
                    onReorder: (oldI, newI) async {
                      if (newI > oldI) newI--;
                      setState(() {
                        final p = doc.pages.removeAt(oldI);
                        doc.pages.insert(newI, p);
                      });
                      await Store.save();
                    },
                    itemBuilder: (ctx, i) {
                      return ListTile(
                        key: ValueKey(doc.pages[i]),
                        leading: SizedBox(
                          width: 56,
                          height: 72,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: Image.file(
                              File(doc.pagePath(i)),
                              fit: BoxFit.cover,
                              cacheWidth: 200,
                            ),
                          ),
                        ),
                        title: Text('Page ${i + 1}'),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) =>
                                  PageViewer(path: doc.pagePath(i))),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => removePage(i),
                            ),
                            ReorderableDragStartListener(
                              index: i,
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.drag_handle),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: busy ? null : addMore,
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: const Text('Add'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: (busy || empty) ? null : savePdf,
                  icon: const Icon(Icons.save_alt),
                  label: const Text('Save'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: (busy || empty) ? null : sharePdf,
                  icon: const Icon(Icons.share),
                  label: const Text('Share'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PageViewer extends StatelessWidget {
  const PageViewer({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: InteractiveViewer(
        minScale: 1,
        maxScale: 5,
        child: Center(child: Image.file(File(path))),
      ),
    );
  }
}
