import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../util.dart';

/// Plays the sealing / reprint video segments with the custody timeline (prints, checklist, GPS) beside them.
class VideoScreen extends StatefulWidget {
  final Json sub;
  const VideoScreen({super.key, required this.sub});
  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  late final List<Map> _videos = (widget.sub['media'] as List).cast<Map>().where((m) => m['kind'] == 'video' || m['kind'] == 'reprint_video').toList();
  late final List<Map> _timeline = (widget.sub['events'] as List).cast<Map>().where((e) => e['videoOffsetMs'] != null).toList();
  VideoPlayerController? _c;
  int _index = 0;
  String? _error;
  bool _opening = false;

  bool get _inline => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    if (_videos.isNotEmpty && _inline) _play(0);
  }

  Future<void> _play(int i) async {
    final old = _c;
    setState(() {
      _index = i;
      _c = null;
      _error = null;
    });
    await old?.dispose();
    final c = VideoPlayerController.networkUrl(Uri.parse(Api.I.mediaUrl(_videos[i]['id'] as String)), httpHeaders: Api.I.authHeader);
    try {
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _c = c);
      await c.play();
    } catch (e) {
      await c.dispose();
      if (mounted) setState(() => _error = 'Cannot play video: $e');
    }
  }

  Future<void> _openExternal(int i) async {
    setState(() => _opening = true);
    try {
      final m = _videos[i];
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/${widget.sub['sampleCode']}_${m['kind']}_${i + 1}.mp4');
      await Api.I.download(m['id'] as String, f);
      await launchUrl(Uri.file(f.path));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  /// Offset of the selected segment inside the whole recording (stored by the app at upload).
  int get _segOffset => ((_videos.isEmpty ? null : (_videos[_index]['meta'] as Map?)?['offsetMs']) as num?)?.toInt() ?? 0;

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      appBar: AppBar(title: Text('Video · ${widget.sub['sampleCode']}')),
      body: _videos.isEmpty
          ? const Center(child: Text('No video uploaded.'))
          : ListView(padding: const EdgeInsets.all(12), children: [
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (var i = 0; i < _videos.length; i++)
                  ChoiceChip(
                    selected: i == _index,
                    label: Text('${_videos[i]['kind'] == 'video' ? 'Sealing' : 'Reprint'} ${i + 1} · ${fmtDur(Duration(milliseconds: ((_videos[i]['durationMs'] as num?) ?? 0).toInt()))}'),
                    onSelected: (_) => _inline ? _play(i) : setState(() => _index = i),
                  ),
              ]),
              const SizedBox(height: 10),
              if (_inline)
                AspectRatio(
                  aspectRatio: c != null && c.value.isInitialized ? c.value.aspectRatio : 9 / 16,
                  child: Container(
                    color: Colors.black,
                    child: c != null && c.value.isInitialized
                        ? Stack(alignment: Alignment.bottomCenter, children: [
                            VideoPlayer(c),
                            VideoProgressIndicator(c, allowScrubbing: true),
                            Center(
                              child: IconButton(
                                iconSize: 56,
                                color: Colors.white70,
                                icon: ValueListenableBuilder<VideoPlayerValue>(
                                  valueListenable: c,
                                  builder: (_, v, __) => Icon(v.isPlaying ? Icons.pause_circle : Icons.play_circle),
                                ),
                                onPressed: () => c.value.isPlaying ? c.pause() : c.play(),
                              ),
                            ),
                          ])
                        : Center(child: _error != null ? Text(_error!, style: const TextStyle(color: Colors.white)) : const CircularProgressIndicator()),
                  ),
                )
              else
                FilledButton.icon(
                  onPressed: _opening ? null : () => _openExternal(_index),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(_opening ? 'Downloading…' : 'Open video in the system player'),
                ),
              const SizedBox(height: 8),
              Text('SHA-256 ${_videos[_index]['sha256']}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
              const SizedBox(height: 14),
              Text('Custody timeline', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const Text('Times are from the start of recording. Tap to jump there in the sealing video.'),
              const SizedBox(height: 6),
              for (final e in _timeline)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Text(fmtDur(Duration(milliseconds: (e['videoOffsetMs'] as num).toInt())), style: const TextStyle(fontWeight: FontWeight.w800)),
                  title: Text(e['message'] as String),
                  subtitle: Text('${fmtDate(e['at'])}${e['actor'] != null ? ' · ${e['actor']}' : ''}'),
                  onTap: c == null
                      ? null
                      : () {
                          final pos = (e['videoOffsetMs'] as num).toInt() - _segOffset;
                          if (pos >= 0 && pos <= c.value.duration.inMilliseconds) c.seekTo(Duration(milliseconds: pos));
                        },
                ),
            ]),
    );
  }
}
