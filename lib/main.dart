import 'dart:async';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.nava.player.channel.audio',
    androidNotificationChannelName: 'پخش موسیقی نوا پلیر',
    androidNotificationOngoing: true,
  );
  runApp(const NavaPlayerApp());
}

class NavaPlayerApp extends StatelessWidget {
  const NavaPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'نوا پلیر',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        cardColor: const Color(0xFF1E293B),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFF818CF8),
          surface: Color(0xFF1E293B),
        ),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final OnAudioQuery _audioQuery = OnAudioQuery();
  final AudioPlayer _player = AudioPlayer();

  List<SongModel> _allSongs = [];
  List<SongModel> _filteredSongs = [];
  Set<int> _favoriteIds = {};
  int _currentIndex = -1;
  int _selectedTab = 0; // 0: آهنگ‌ها, 1: پوشه‌ها, 2: علاقه‌مندی‌ها
  bool _hasPermission = false;
  bool _isLoading = true;

  Timer? _sleepTimer;
  int? _sleepMinutesLeft;

  @override
  void initState() {
    super.initState();
    _loadFavorites();
    _checkAndRequestPermission();
    _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _playNext();
      }
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('favorites') ?? [];
    setState(() {
      _favoriteIds = saved.map(int.parse).toSet();
    });
  }

  Future<void> _toggleFavorite(int songId) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      if (_favoriteIds.contains(songId)) {
        _favoriteIds.remove(songId);
      } else {
        _favoriteIds.add(songId);
      }
    });
    await prefs.setStringList(
      'favorites',
      _favoriteIds.map((e) => e.toString()).toList(),
    );
  }

  Future<void> _checkAndRequestPermission() async {
    setState(() => _isLoading = true);

    PermissionStatus audioStatus = await Permission.audio.request();
    PermissionStatus storageStatus = await Permission.storage.request();

    if (audioStatus.isGranted || storageStatus.isGranted) {
      _hasPermission = true;
      await _scanAllSongs();
    } else {
      _hasPermission = false;
    }

    setState(() => _isLoading = false);
  }

  Future<void> _scanAllSongs() async {
    final songs = await _audioQuery.querySongs(
      sortType: SongSortType.DATE_ADDED,
      orderType: OrderType.DESC_OR_GREATER,
      uriType: UriType.EXTERNAL,
      ignoreCase: true,
    );

    final validSongs = songs.where((s) => (s.duration ?? 0) > 10000).toList();

    setState(() {
      _allSongs = validSongs;
      _filteredSongs = validSongs;
    });
  }

  void _filterSongs(String query) {
    setState(() {
      _filteredSongs = _allSongs.where((song) {
        final title = song.title.toLowerCase();
        final artist = (song.artist ?? '').toLowerCase();
        return title.contains(query.toLowerCase()) ||
            artist.contains(query.toLowerCase());
      }).toList();
    });
  }

  Future<void> _playSong(int index, List<SongModel> list) async {
    try {
      final song = list[index];
      final globalIndex = _allSongs.indexWhere((s) => s.id == song.id);
      setState(() => _currentIndex = globalIndex);

      await _player.setAudioSource(
        AudioSource.uri(
          Uri.parse(song.uri!),
          tag: MediaItem(
            id: song.id.toString(),
            album: song.album ?? 'نوا پلیر',
            title: song.title,
            artist: song.artist ?? 'خواننده ناشناس',
          ),
        ),
      );
      await _player.play();
    } catch (e) {
      debugPrint('خطا در پخش آهنگ: $e');
    }
  }

  void _playNext() {
    if (_allSongs.isEmpty) return;
    final next = (_currentIndex + 1) % _allSongs.length;
    _playSong(next, _allSongs);
  }

  void _playPrevious() {
    if (_allSongs.isEmpty) return;
    final prev = (_currentIndex - 1 + _allSongs.length) % _allSongs.length;
    _playSong(prev, _allSongs);
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes == 0) {
      setState(() => _sleepMinutesLeft = null);
      return;
    }
    setState(() => _sleepMinutesLeft = minutes);
    _sleepTimer = Timer(Duration(minutes: minutes), () async {
      for (double v = 1.0; v >= 0.0; v -= 0.1) {
        await _player.setVolume(v < 0 ? 0 : v);
        await Future.delayed(const Duration(milliseconds: 200));
      }
      await _player.pause();
      await _player.setVolume(1.0);
      if (mounted) setState(() => _sleepMinutesLeft = null);
    });
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(color: Color(0xFF38BDF8)),
              SizedBox(height: 16),
              Text('در حال اسکن تمام آهنگ‌های گوشی...'),
            ],
          ),
        ),
      );
    }

    if (!_hasPermission) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.library_music, size: 72, color: Color(0xFF38BDF8)),
                const SizedBox(height: 16),
                const Text(
                  'نوا پلیر برای پیدا کردن آهنگ‌های گوشی شما (از جمله پوشه Download) به مجوز دسترسی نیاز دارد.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: _checkAndRequestPermission,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                  ),
                  child: const Text('اجازه دسترسی و اسکن خودکار'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final currentSong = _currentIndex >= 0 ? _allSongs[_currentIndex] : null;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: const Text('نوا پلیر', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'اسکن مجدد',
            onPressed: _scanAllSongs,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_selectedTab == 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                onChanged: _filterSongs,
                decoration: InputDecoration(
                  hintText: 'جستجو بین ${_allSongs.length} آهنگ...',
                  prefixIcon: const Icon(Icons.search),
                  filled: true,
                  fillColor: const Color(0xFF1E293B),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          Expanded(child: _buildTabContent()),
          if (currentSong != null) _buildMiniPlayer(currentSong),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        backgroundColor: const Color(0xFF1E293B),
        selectedItemColor: const Color(0xFF38BDF8),
        unselectedItemColor: const Color(0xFF94A3B8),
        currentIndex: _selectedTab,
        onTap: (i) => setState(() => _selectedTab = i),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.music_note), label: 'آهنگ‌ها'),
          BottomNavigationBarItem(icon: Icon(Icons.folder), label: 'پوشه‌ها'),
          BottomNavigationBarItem(icon: Icon(Icons.favorite), label: 'علاقه‌مندی‌ها'),
        ],
      ),
    );
  }

  Widget _buildTabContent() {
    if (_selectedTab == 0) {
      return _buildSongList(_filteredSongs);
    } else if (_selectedTab == 1) {
      final Map<String, List<SongModel>> folders = {};
      for (var song in _allSongs) {
        final parts = song.data.split('/');
        final folderName = parts.length > 1 ? parts[parts.length - 2] : 'سایر';
        folders.putIfAbsent(folderName, () => []).add(song);
      }
      final folderNames = folders.keys.toList();
      return ListView.builder(
        itemCount: folderNames.length,
        itemBuilder: (context, index) {
          final name = folderNames[index];
          final songsInFolder = folders[name]!;
          return ExpansionTile(
            leading: const Icon(Icons.folder, color: Color(0xFF38BDF8)),
            title: Text(name),
            subtitle: Text('${songsInFolder.length} آهنگ'),
            children: songsInFolder
                .asMap()
                .entries
                .map((entry) => _buildSongTile(entry.value, entry.key, songsInFolder))
                .toList(),
          );
        },
      );
    } else {
      final favSongs = _allSongs.where((s) => _favoriteIds.contains(s.id)).toList();
      if (favSongs.isEmpty) {
        return const Center(child: Text('هنوز آهنگی به علاقه‌مندی‌ها اضافه نشده'));
      }
      return _buildSongList(favSongs);
    }
  }

  Widget _buildSongList(List<SongModel> songs) {
    if (songs.isEmpty) {
      return const Center(child: Text('آهنگی پیدا نشد'));
    }
    return ListView.builder(
      itemCount: songs.length,
      itemBuilder: (context, index) => _buildSongTile(songs[index], index, songs),
    );
  }

  Widget _buildSongTile(SongModel song, int index, List<SongModel> list) {
    final isPlaying = _currentIndex >= 0 && _allSongs[_currentIndex].id == song.id;
    final isFav = _favoriteIds.contains(song.id);

    return ListTile(
      leading: QueryArtworkWidget(
        id: song.id,
        type: ArtworkType.AUDIO,
        nullArtworkWidget: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.music_note, color: Color(0xFF38BDF8)),
        ),
      ),
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isPlaying ? const Color(0xFF38BDF8) : Colors.white,
          fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      subtitle: Text(
        song.artist ?? 'خواننده ناشناس',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
      ),
      trailing: IconButton(
        icon: Icon(
          isFav ? Icons.favorite : Icons.favorite_border,
          color: isFav ? Colors.pinkAccent : const Color(0xFF94A3B8),
        ),
        onPressed: () => _toggleFavorite(song.id),
      ),
      onTap: () {
        _playSong(index, list);
        _openFullPlayer();
      },
    );
  }

  Widget _buildMiniPlayer(SongModel song) {
    return GestureDetector(
      onTap: _openFullPlayer,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        color: const Color(0xFF1E293B),
        child: Row(
          children: [
            const Icon(Icons.graphic_eq, color: Color(0xFF38BDF8)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              icon: Icon(_player.playing ? Icons.pause : Icons.play_arrow),
              onPressed: () => _player.playing ? _player.pause() : _player.play(),
            ),
            IconButton(
              icon: const Icon(Icons.skip_next),
              onPressed: _playNext,
            ),
          ],
        ),
      ),
    );
  }

  void _openFullPlayer() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F172A),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final song = _allSongs[_currentIndex];
            return Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 220,
                    height: 220,
                    child: QueryArtworkWidget(
                      id: song.id,
                      type: ArtworkType.AUDIO,
                      artworkBorder: BorderRadius.circular(24),
                      nullArtworkWidget: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: const Icon(Icons.music_note, size: 80, color: Color(0xFF38BDF8)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    song.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    song.artist ?? 'خواننده ناشناس',
                    style: const TextStyle(color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 20),
                  StreamBuilder<Duration>(
                    stream: _player.positionStream,
                    builder: (context, snapshot) {
                      final pos = snapshot.data ?? Duration.zero;
                      final dur = _player.duration ?? Duration.zero;
                      final maxVal = dur.inMilliseconds.toDouble().clamp(1.0, double.infinity);
                      return Slider(
                        activeColor: const Color(0xFF38BDF8),
                        min: 0,
                        max: maxVal,
                        value: pos.inMilliseconds.toDouble().clamp(0.0, maxVal),
                        onChanged: (val) => _player.seek(Duration(milliseconds: val.toInt())),
                      );
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.skip_previous, size: 36),
                        onPressed: () {
                          _playPrevious();
                          setModalState(() {});
                        },
                      ),
                      CircleAvatar(
                        radius: 32,
                        backgroundColor: const Color(0xFF38BDF8),
                        child: IconButton(
                          icon: Icon(
                            _player.playing ? Icons.pause : Icons.play_arrow,
                            color: Colors.black,
                            size: 36,
                          ),
                          onPressed: () {
                            _player.playing ? _player.pause() : _player.play();
                            setModalState(() {});
                          },
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.skip_next, size: 36),
                        onPressed: () {
                          _playNext();
                          setModalState(() {});
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.bedtime, color: Color(0xFF818CF8)),
                      const SizedBox(width: 8),
                      DropdownButton<int>(
                        value: _sleepMinutesLeft ?? 0,
                        dropdownColor: const Color(0xFF1E293B),
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('تایمر خواب: خاموش')),
                          DropdownMenuItem(value: 15, child: Text('۱۵ دقیقه')),
                          DropdownMenuItem(value: 30, child: Text('۳۰ دقیقه')),
                          DropdownMenuItem(value: 60, child: Text('۶۰ دقیقه')),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            _setSleepTimer(val);
                            setModalState(() {});
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
