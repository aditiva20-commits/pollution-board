import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../demo.dart';
import '../util.dart';
import '../widgets/common.dart';

/// Plays the sealing video and the lab receiving video side by side (stacked on phones) with one set of
/// controls, so the seal and both labels can be compared at collection and on arrival. Each video's
/// custody events are listed and jump to that moment.
class VideoScreen extends StatefulWidget {
  final Json sub;
  const VideoScreen({super.key, required this.sub});
  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _Side {
  final String title, tag;
  final List<Map> videos;
  int index = 0;
  VideoPlayerController? c;
  String? error;
  _Side(this.title, this.tag, this.videos);
  int get offsetMs => (((videos.isEmpty ? null : (videos[index]['meta'] as Map?)?['offsetMs']) as num?) ?? 0).toInt();
}

class _VideoScreenState extends State<VideoScreen> {
  late final List<Map> _media = (widget.sub['media'] as List).cast<Map>();
  late final List<_Side> _sides = [
    _Side('At collection', 'collection', _media.where((m) => m['kind'] == 'video').toList()),
    _Side('At the lab', 'lab', _media.where((m) => m['kind'] == 'lab_video').toList()),
    _Side('Reprint', 'reprint', _media.where((m) => m['kind'] == 'reprint_video').toList()),
  ].where((s) => s.videos.isNotEmpty).toList();
  late final List<Map> _events = (widget.sub['events'] as List).cast<Map>().where((e) => e['videoOffsetMs'] != null).toList()
    ..sort((a, b) => (a['videoOffsetMs'] as num).compareTo(b['videoOffsetMs'] as num));
  bool _opening = false;

  bool get _inline => Demo.on || Platform.isAndroid || Platform.isIOS;
  List<_Side> get _shown => _sides.take(2).toList();

  @override
  void initState() {
    super.initState();
    if (_inline) {
      for (final s in _shown) {
        _load(s, 0);
      }
    }
  }

  @override
  void dispose() {
    for (final s in _sides) {
      s.c?.dispose();
    }
    super.dispose();
  }

  Future<void> _load(_Side s, int i) async {
    if (Demo.on) return;
    final old = s.c;
    setState(() {
      s.index = i;
      s.c = null;
      s.error = null;
    });
    await old?.dispose();
    final c = VideoPlayerController.networkUrl(Uri.parse(Api.I.mediaUrl(s.videos[i]['id'] as String)), httpHeaders: Api.I.authHeader);
    try {
      await c.initialize();
      c.addListener(() {
        if (mounted) setState(() {});
      });
      if (!mounted) return c.dispose();
      setState(() => s.c = c);
    } catch (e) {
      await c.dispose();
      if (mounted) setState(() => s.error = 'Cannot play: $e');
    }
  }

  List<VideoPlayerController> get _ready => _shown.map((s) => s.c).whereType<VideoPlayerController>().where((c) => c.value.isInitialized).toList();
  bool get _playing => _ready.any((c) => c.value.isPlaying);
  Duration get _longest => _ready.fold(Duration.zero, (a, c) => c.value.duration > a ? c.value.duration : a);
  Duration get _pos => _ready.isEmpty ? Duration.zero : _ready.map((c) => c.value.position).reduce((a, b) => a > b ? a : b);

  /// Synchronised controls: both videos play, pause and seek together (by time since each recording started).
  Future<void> _toggle() async {
    if (_playing) {
      for (final c in _ready) {
        await c.pause();
      }
    } else {
      for (final c in _ready) {
        if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
      }
      await Future.wait(_ready.map((c) => c.play()));
    }
  }

  Future<void> _seekAll(Duration d) async {
    await Future.wait(_ready.map((c) => c.seekTo(d > c.value.duration ? c.value.duration : d)));
  }

  Future<void> _jump(Map e) async {
    final tag = (e['video'] as String?) ?? 'collection';
    final side = _shown.where((s) => s.tag == tag).firstOrNull;
    final c = side?.c;
    if (side == null || c == null) return;
    final ms = (e['videoOffsetMs'] as num).toInt() - side.offsetMs;
    if (ms >= 0 && ms <= c.value.duration.inMilliseconds) await c.seekTo(Duration(milliseconds: ms));
  }

  Future<void> _openExternal(_Side s) async {
    setState(() => _opening = true);
    try {
      final m = s.videos[s.index];
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/${widget.sub['sampleCode']}_${m['kind']}_${s.index + 1}.mp4');
      await Api.I.download(m['id'] as String, f);
      await launchUrl(Uri.file(f.path));
    } catch (e) {
      if (mounted) showMsg(context, e, error: true);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _player(_Side s) {
    final c = s.c;
    final v = s.videos[s.index];
    final spec = (v['meta'] as Map?)?['video'] as Map?;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w800))),
        if (s.videos.length > 1)
          DropdownButton<int>(
            value: s.index,
            items: [for (var i = 0; i < s.videos.length; i++) DropdownMenuItem(value: i, child: Text('Part ${i + 1}'))],
            onChanged: (i) {
              if (i == null) return;
              if (_inline) {
                _load(s, i);
              } else {
                setState(() => s.index = i);
              }
            },
          ),
      ]),
      const SizedBox(height: 4),
      if (_inline)
        AspectRatio(
          aspectRatio: c != null && c.value.isInitialized ? c.value.aspectRatio : 9 / 16,
          child: Container(
            color: Colors.black,
            child: Demo.on
                ? Stack(fit: StackFit.expand, children: [DemoScene(seed: s.videos.length * 7 + s.index + (identical(s, _sides.first) ? 3 : 11)), const Center(child: Icon(Icons.play_circle_fill, color: Colors.white70, size: 56))])
                : c != null && c.value.isInitialized
                ? Stack(alignment: Alignment.bottomCenter, children: [VideoPlayer(c), VideoProgressIndicator(c, allowScrubbing: true)])
                : Center(child: s.error != null ? Text(s.error!, style: const TextStyle(color: Colors.white)) : const CircularProgressIndicator()),
          ),
        )
      else
        OutlinedButton.icon(onPressed: _opening ? null : () => _openExternal(s), icon: const Icon(Icons.open_in_new), label: const Text('Open in the system player')),
      const SizedBox(height: 4),
      Text(
        [
          fmtDur(Duration(milliseconds: ((v['durationMs'] as num?) ?? 0).toInt())),
          if (spec != null) '${spec['codec']} ${spec['width']}×${spec['height']} ${spec['fps'] ?? '?'} fps ${spec['videoKbps'] ?? '?'} kbit/s',
          'SHA-256 ${shortHash(v['sha256'])}',
        ].join(' · '),
        style: const TextStyle(fontSize: 11.5),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 700;
    final shown = _shown;
    final total = _longest;
    final pos = _pos;
    return Scaffold(
      appBar: PbBar(title: Text('Videos · ${widget.sub['sampleCode']}')),
      body: _sides.isEmpty
          ? const Center(child: Text('No video uploaded.'))
          : ListView(padding: const EdgeInsets.all(12), children: [
              if (shown.length > 1)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('Both videos play together. Compare the seal and labels H and V at collection and on arrival at the lab.'),
                ),
              if (wide && shown.length > 1)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final s in shown) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: _player(s))),
                ])
              else
                for (final s in shown) Padding(padding: const EdgeInsets.only(bottom: 12), child: _player(s)),
              if (_inline && _ready.isNotEmpty) ...[
                Row(children: [
                  IconButton.filled(iconSize: 30, onPressed: _toggle, icon: Icon(_playing ? Icons.pause : Icons.play_arrow)),
                  Expanded(
                    child: Slider(
                      value: total.inMilliseconds == 0 ? 0 : pos.inMilliseconds.clamp(0, total.inMilliseconds).toDouble(),
                      max: total.inMilliseconds == 0 ? 1 : total.inMilliseconds.toDouble(),
                      onChanged: (v) => _seekAll(Duration(milliseconds: v.round())),
                    ),
                  ),
                  Text('${fmtDur(pos)} / ${fmtDur(total)}'),
                ]),
              ],
              if (_sides.length > 2)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text('Reprint video: ${_sides[2].videos.length} part(s) – open from the sample page portal.')),
              const SizedBox(height: 12),
              for (final s in shown) ...[
                Text('${s.title} – events', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                for (final e in _events.where((e) => ((e['video'] as String?) ?? 'collection') == s.tag))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Text(fmtDur(Duration(milliseconds: (e['videoOffsetMs'] as num).toInt())), style: const TextStyle(fontWeight: FontWeight.w800)),
                    title: Text(e['message'] as String),
                    subtitle: Text('${fmtDate(e['at'])}${e['actor'] != null ? ' · ${e['actor']}' : ''}'),
                    onTap: () => _jump(e),
                  ),
                const SizedBox(height: 8),
              ],
            ]),
    );
  }
}
