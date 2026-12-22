import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// Cross-platform document viewer (Android + Flutter Web) using `pdfrx` for
/// real PDF rendering and `InteractiveViewer` for images. Automatically
/// regenerates fresh 1-hour signed URLs from durable `storage_path`.
class PdfScreen extends StatefulWidget {
  const PdfScreen({super.key});

  @override
  State<PdfScreen> createState() => _PdfScreenState();
}

class _PdfScreenState extends State<PdfScreen> {
  String _url = '';
  String _storagePath = '';
  String _title = 'Document Viewer';
  String _summary = '';
  String? _mimeType;
  bool _resolving = false;
  bool _argsInitialized = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsInitialized) return;
    _argsInitialized = true;

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      _url = (args['url'] ?? args['signed_url'] ?? args['file_url'] ?? '').toString().trim();
      _storagePath = (args['storage_path'] ?? '').toString().trim();
      _title = (args['title'] ?? args['file_name'] ?? 'Document Viewer').toString();
      _summary = (args['summary'] ?? args['plain_summary'] ?? '').toString();
      _mimeType = args['mime_type']?.toString();
    }

    // If url is a durable storage path or empty, regenerate a fresh signed URL.
    if (!_url.startsWith('http') && (_storagePath.isNotEmpty || _url.isNotEmpty)) {
      if (_storagePath.isEmpty) _storagePath = _url;
      _refreshSignedUrl();
    }
  }

  Future<void> _refreshSignedUrl() async {
    if (_storagePath.isEmpty) return;
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final fresh = await Supabase.instance.client.storage
          .from('careflow-reports')
          .createSignedUrl(_storagePath, 3600);
      if (mounted) {
        setState(() {
          _url = fresh;
          _resolving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _resolving = false;
          _error = 'Could not load secure document link: $e';
        });
      }
    }
  }

  bool _isImage(String url, String? mime) {
    final m = (mime ?? '').toLowerCase();
    if (m.startsWith('image/')) return true;
    final lowerUrl = url.toLowerCase();
    return lowerUrl.contains('.png') ||
        lowerUrl.contains('.jpg') ||
        lowerUrl.contains('.jpeg') ||
        lowerUrl.contains('.webp') ||
        lowerUrl.contains('.heic') ||
        lowerUrl.contains('.heif');
  }

  Future<void> _openExternally() async {
    if (!_url.startsWith('http')) return;
    final uri = Uri.parse(_url);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open document externally: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isImg = _url.isNotEmpty && _isImage(_url, _mimeType);

    return Scaffold(
      appBar: AppBar(
        title: Text(_title, overflow: TextOverflow.ellipsis),
        actions: [
          if (_storagePath.isNotEmpty)
            IconButton(
              tooltip: 'Refresh secure link',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _resolving ? null : _refreshSignedUrl,
            ),
          if (_url.startsWith('http')) ...[
            IconButton(
              tooltip: 'Open in browser / download',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: _openExternally,
            ),
            IconButton(
              tooltip: 'Copy document link',
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _url));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Signed document link copied.')),
                );
              },
            ),
          ],
        ],
      ),
      body: _resolving
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 44, color: Colors.redAccent),
                        const SizedBox(height: 10),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _refreshSignedUrl,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : !_url.startsWith('http')
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No document URL provided.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                    )
                  : isImg
                      ? InteractiveViewer(
                          minScale: 0.5,
                          maxScale: 4.5,
                          child: Center(
                            child: Image.network(
                              _url,
                              fit: BoxFit.contain,
                              loadingBuilder: (context, child, progress) {
                                if (progress == null) return child;
                                return const Center(child: CircularProgressIndicator());
                              },
                              errorBuilder: (_, _, _) => const Padding(
                                padding: EdgeInsets.all(24),
                                child: Text(
                                  'Could not render image preview. Tap refresh or open in browser.',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            Expanded(
                              child: PdfViewer.uri(
                                Uri.parse(_url),
                                params: PdfViewerParams(
                                  errorBannerBuilder: (ctx, error, stack, docRef) =>
                                      Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.picture_as_pdf_rounded,
                                            size: 48,
                                            color: Color(0xFFDC2626),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            'Could not display PDF inline.\n$error',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(fontSize: 13),
                                          ),
                                          const SizedBox(height: 12),
                                          if (_summary.isNotEmpty)
                                            Container(
                                              padding: const EdgeInsets.all(12),
                                              margin: const EdgeInsets.only(bottom: 12),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF1F5F9),
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                _summary,
                                                maxLines: 6,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontSize: 12.5),
                                              ),
                                            ),
                                          FilledButton.icon(
                                            onPressed: _openExternally,
                                            icon: const Icon(Icons.open_in_new_rounded),
                                            label: const Text('Open / Download PDF'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
    );
  }
}
