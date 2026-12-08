import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PdfScreen extends StatelessWidget {
  const PdfScreen({super.key});

  bool _isImage(String url, String? mime) {
    final m = (mime ?? '').toLowerCase();
    if (m.startsWith('image/')) return true;
    final lowerUrl = url.toLowerCase();
    return lowerUrl.contains('.png') ||
        lowerUrl.contains('.jpg') ||
        lowerUrl.contains('.jpeg') ||
        lowerUrl.contains('.webp');
  }

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    String url = '';
    String title = 'Document Viewer';
    String summary = '';
    String? mimeType;

    if (args is Map) {
      url = (args['url'] ?? args['signed_url'] ?? args['file_url'] ?? '').toString();
      title = (args['title'] ?? args['file_name'] ?? 'Document Viewer').toString();
      summary = (args['summary'] ?? args['plain_summary'] ?? '').toString();
      mimeType = args['mime_type']?.toString();
    }

    final isImg = url.isNotEmpty && _isImage(url, mimeType);

    return Scaffold(
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          if (url.startsWith('http'))
            IconButton(
              tooltip: 'Copy document link',
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: url));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Signed document link copied.')),
                );
              },
            ),
        ],
      ),
      body: url.isEmpty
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
                  maxScale: 4.0,
                  child: Center(
                    child: Image.network(
                      url,
                      fit: BoxFit.contain,
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return const Center(child: CircularProgressIndicator());
                      },
                      errorBuilder: (_, _, _) => const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Could not render image preview. Copy the signed link above to open it.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.picture_as_pdf_rounded,
                                  size: 28, color: Color(0xFFDC2626)),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  title,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (summary.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              summary,
                              style: const TextStyle(fontSize: 13.5, height: 1.4),
                            ),
                          ],
                          const SizedBox(height: 14),
                          const Text(
                            'Private Signed URL (valid 1 hour):',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          SelectableText(
                            url,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Colors.blueGrey,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }
}
