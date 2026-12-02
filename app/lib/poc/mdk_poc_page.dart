// MDK POC（2026-12-01，feat/ios-mdk-poc 分支）
//
// 目的：**只验证一件事** —— fvp/MDK 能不能在 iOS 上播我们的红果流，并且走硬解。
//
// 为什么不接进 playback_session：那是 6079 行的核心，改动面太大。
// POC 用一个独立页面，不复用任何播放会话逻辑，失败了删文件就行。
//
// 入口：`--dart-define=MDK_POC=1` 启动即进本页（见 main.dart `_BootGate`）。
//
// 验收四条（缺一不可）：
//   1. 能出画面（截图确认，不是黑屏）
//   2. 日志里出现 videocodecd / AppleAVD（硬解真的开了）
//   3. 分辨率、时长正常显示
//   4. 连看 3 分钟不出错
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fvp/mdk.dart' as mdk;

import '../data/net/api.dart';

class MdkPocPage extends StatefulWidget {
  const MdkPocPage({super.key});

  @override
  State<MdkPocPage> createState() => _MdkPocPageState();
}

class _MdkPocPageState extends State<MdkPocPage> {
  final TextEditingController _sidCtl = TextEditingController(text: '7621226646028160024');
  final TextEditingController _epCtl = TextEditingController(text: '1');

  mdk.Player? _p;
  String _status = '待开始';
  String _detail = '';
  bool _busy = false;

  @override
  void dispose() {
    _p?.dispose();
    _sidCtl.dispose();
    _epCtl.dispose();
    super.dispose();
  }

  void _log(String s) {
    debugPrint('[mdkpoc] $s');
    if (!mounted) return;
    setState(() => _detail = '$s\n$_detail'.split('\n').take(14).join('\n'));
  }

  Future<void> _stop() async {
    final p = _p;
    _p = null;
    if (p != null) {
      try {
        p.dispose();
      } catch (e) {
        _log('dispose err $e');
      }
    }
    if (mounted) setState(() => _status = '已停止');
  }

  Future<void> _play() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '取流中…';
      _detail = '';
    });
    await _stop();
    setState(() => _status = '取流中…');

    final sid = int.tryParse(_sidCtl.text.trim()) ?? 0;
    final ep = int.tryParse(_epCtl.text.trim()) ?? 1;
    if (sid <= 0) {
      setState(() {
        _status = 'sid 无效';
        _busy = false;
      });
      return;
    }

    try {
      final d = await Api.hgPlay(sid, ep);
      if (d == null) {
        setState(() {
          _status = 'hgPlay 返回空';
          _busy = false;
        });
        return;
      }
      final key = '${d['key'] ?? ''}';
      final streams = ((d['streams'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => '${e['url'] ?? ''}'.startsWith('http'))
          .toList();
      _log('key=${key.length} streams=${streams.length}');
      if (streams.isEmpty) {
        setState(() {
          _status = '没有可播地址';
          _busy = false;
        });
        return;
      }
      // 播放侧规则：playable 的在前（服务端按真实编码排好），拿第一条
      final pick = streams.firstWhere(
        (e) => e['playable'] != false,
        orElse: () => streams.first,
      );
      final url = '${pick['url']}';
      final def = '${pick['definition'] ?? '?'}';
      _log('pick def=$def');

      final p = mdk.Player();
      _p = p;
      p.videoDecoders = const ['VT', 'hap', 'FFmpeg'];
      if (key.isNotEmpty) {
        // ffmpeg 的 CENC key 走 avformat 层选项（这就是 1.0.26 用的那条老路）
        p.setProperty('avformat.options', 'decryption_key=$key');
      }
      p.setProperty('avformat.timeout', '10000');
      p.media = url;
      setState(() => _status = 'prepare…');
      final r = await p.prepare();
      _log('prepare=$r');
      if (r < 0) {
        setState(() => _status = 'prepare 失败 r=$r');
        _busy = false;
        return;
      }
      p.state = mdk.PlaybackState.playing;
      final size = await p.textureSize;
      _log('textureSize=$size');
      setState(() {
        _status = '播放中 def=$def size=$size';
      });
    } catch (e) {
      _log('err $e');
      setState(() => _status = '出错：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return Scaffold(
      appBar: AppBar(
        title: const Text('MDK POC'),
        actions: [
          IconButton(onPressed: _stop, icon: const Icon(Icons.stop)),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sidCtl,
                    decoration: const InputDecoration(
                      labelText: 'sid',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 70,
                  child: TextField(
                    controller: _epCtl,
                    decoration: const InputDecoration(
                      labelText: 'ep',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : _play,
                  child: const Text('播放'),
                ),
              ],
            ),
          ),
          Text(_status, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Expanded(
            child: p == null
                ? const Center(child: Text('未开始'))
                : ValueListenableBuilder<int?>(
                    valueListenable: p.textureId,
                    builder: (context, id, _) {
                      if (id == null) {
                        return const Center(child: Text('等待纹理…'));
                      }
                      return Container(
                        color: Colors.black,
                        child: Texture(textureId: id),
                      );
                    },
                  ),
          ),
          Container(
            height: 170,
            width: double.infinity,
            color: const Color(0xFF111111),
            padding: const EdgeInsets.all(6),
            child: SingleChildScrollView(
              child: Text(
                _detail,
                style: const TextStyle(
                  color: Color(0xFF88FF88),
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
