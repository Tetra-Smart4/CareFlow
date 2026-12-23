import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../services/offline_file_cache_service.dart';
import '../../../services/offline_sync_service.dart';

/// Cross-platform document viewer (Android + Flutter Web) using `pdfrx` for
/// real PDF rendering and `InteractiveViewer` for images.
///
/// Offline-first behavior:
/// - Keys cached files strictly by durable **`storage_path`** (not rotating
///   1-hour signed URLs).
/// - On Android, saves a local copy automatically whenever viewed and displays
///   an "Available Offline" badge.
/// - On Flutter Web, fails gracefully when offline for uncached binaries.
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
  Uint8List? _cachedBytes;
  bool _availableOffline = false;
  bool _resolving = false;
  bool _argsInitialized = false;
  String? _error;

  String? get _userId {
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_argsInitialized) return;
    _argsInitialized = true;

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      _url = (args['url'] ?? args['signed_url'] ?? args['file_url'] ?? '')
          .toString()
          .trim();
      _storagePath = (args['storage_path'] ?? '').toString().trim();
      _title =
          (args['title'] ?? args['file_name'] ?? 'Document Viewer').toString();
      _summary = (args['summary'] ?? args['plain_summary'] ?? '').toString();
      _mimeType = args['mime_type']?.toString();
    }

    if (!_url.startsWith('http') &&
        (_storagePath.isNotEmpty || _url.isNotEmpty)) {
      if (_storagePath.isEmpty) _storagePath = _url;
    }

    unawaited(_loadOfflineFirst());
  }

  Future<void> _loadOfflineFirst() async {
    final uid = _userId;
    if (uid != null && _storagePath.isNotEmpty) {
      final cached = await OfflineFileCacheService.instance.readCachedBytes(
        userId: uid,
        storagePath: _storagePath,
        mimeType: _mimeType,
      );
      if (cached != null && cached.isNotEmpty && mounted) {
        setState(() {
          _cachedBytes = cached;
          _availableOffline = true;
          _error = null;
          _resolving = false;
        });
        return;
      }
    }

    if (!_url.startsWith('http') && _storagePath.isNotEmpty) {
      await _refreshSignedUrl();
    } else if (_url.startsWith('http') && uid != null && _storagePath.isNotEmpty) {
      // Save local copy in background when viewing online.
      unawaited(_cacheInBackground(uid));
    }
  }

  Future<void> _cacheInBackground(String uid) async {
    final saved = await OfflineFileCacheService.instance.downloadAndCache(
      userId: uid,
      storagePath: _storagePath,
      signedUrl: _url,
      mimeType: _mimeType,
    );
    if (saved != null && saved.isNotEmpty && mounted) {
      setState(() {
        _cachedBytes ??= saved;
        _availableOffline = true;
      });
    }
  }

  Future<void> _refreshSignedUrl() async {
    if (_storagePath.isEmpty) return;
    if (!OfflineSyncService.instance.isOnline.value && _cachedBytes == null) {
      if (mounted) {
        setState(() {
          _resolving = false;
          _error = OfflineFileCacheService.instance.supportsPersistentFiles
              ? 'You are offline and this report is not saved locally yet. Reconnect once to download it for offline viewing.'
              : 'You are offline. Reconnect to view this report file on Web.';
        });
      }
      return;
    }

    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final fresh = await Supabase.instance.client.storage
          .from('careflow-reports')
          .createSignedUrl(_storagePath, 3600)
          .timeout(const Duration(seconds: 10));
      if (mounted) {
        setState(() {
          _url = fresh;
          _resolving = false;
        });
      }
      final uid = _userId;
      if (uid != null) {
        unawaited(_cacheInBackground(uid));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _resolving = false;
          _error = OfflineSyncService.isNetworkError(e)
              ? (OfflineFileCacheService.instance.supportsPersistentFiles
                  ? 'You are offline and this report is not saved on this device yet.'
                  : 'You are offline. Reconnect to load this report on Web.')
              : 'Could not load secure document link: $e';
        });
      }
    }
  }

  bool _isImage(String url, String? mime, String storagePath) {
    final m = (mime ?? '').toLowerCase();
    if (m.startsWith('image/')) return true;
    final lower = '$url $storagePath'.toLowerCase();
    return lower.contains('.png') ||
        lower.contains('.jpg') ||
        lower.contains('.jpeg') ||
        lower.contains('.webp') ||
        lower.contains('.heic') ||
        lower.contains('.heif');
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
    final isImg = _isImage(_url, _mimeType, _storagePath);
    final hasCached = _cachedBytes != null && _cachedBytes!.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_title, overflow: TextOverflow.ellipsis),
            if (_availableOffline)
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.offline_pin_rounded,
                      size: 12, color: Color(0xFF059669)),
                  SizedBox(width: 4),
                  Text(
                    'Available offline',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF059669),
                    ),
                  ),
                ],
              ),
          ],
        ),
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
          : _error != null && !hasCached
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.cloud_off_rounded,
                          size: 44,
                          color: Colors.blueGrey.shade400,
                        ),
                        const SizedBox(height: 10),
                        Text(_error!, textAlign: TextAlign.center),
                        if (_summary.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _summary,
                              maxLines: 8,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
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
              : !hasCached && !_url.startsWith('http')
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No document URL provided.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                    )
                  : isImg
                      ? InteractiveViewer(
                          minScale: 0.5,
                          maxScale: 4.5,
                          child: Center(
                            child: hasCached
                                ? Image.memory(
                                    _cachedBytes!,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, _, _) => const Text(
                                      'Could not render saved image preview.',
                                    ),
                                  )
                                : Image.network(
                                    _url,
                                    fit: BoxFit.contain,
                                    loadingBuilder: (context, child, progress) {
                                      if (progress == null) return child;
                                      return const Center(
                                          child: CircularProgressIndicator());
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
                              child: hasCached
                                  ? PdfViewer.data(
                                      _cachedBytes!,
                                      sourceName: _storagePath.isNotEmpty
                                          ? _storagePath
                                          : _title,
                                      params: PdfViewerParams(
                                        errorBannerBuilder:
                                            (ctx, error, stack, docRef) =>
                                                Center(
                                          child: Padding(
                                            padding: const EdgeInsets.all(24),
                                            child: Text(
                                              'Could not open saved PDF.\n$error',
                                              textAlign: TextAlign.center,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  : PdfViewer.uri(
                                      Uri.parse(_url),
                                      params: PdfViewerParams(
                                        errorBannerBuilder:
                                            (ctx, error, stack, docRef) =>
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
                                                  OfflineSyncService
                                                          .instance.isOnline.value
                                                      ? 'Could not display PDF inline.\n$error'
                                                      : 'You are offline and this PDF is not saved locally yet.',
                                                  textAlign: TextAlign.center,
                                                  style: const TextStyle(
                                                      fontSize: 13),
                                                ),
                                                const SizedBox(height: 12),
                                                if (_summary.isNotEmpty)
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.all(
                                                            12),
                                                    margin:
                                                        const EdgeInsets.only(
                                                            bottom: 12),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                          0xFFF1F5F9),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                    ),
                                                    child: Text(
                                                      _summary,
                                                      maxLines: 6,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                          fontSize: 12.5),
                                                    ),
                                                  ),
                                                if (_url.startsWith('http'))
                                                  FilledButton.icon(
                                                    onPressed: _openExternally,
                                                    icon: const Icon(Icons
                                                        .open_in_new_rounded),
                                                    label: const Text(
                                                        'Open / Download PDF'),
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
