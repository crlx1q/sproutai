import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/sprout_core.dart';
import '../core/api.dart';
import '../models/models.dart';
import 'auth_provider.dart';

final feedProvider = AsyncNotifierProvider<FeedNotifier, List<Post>>(
  FeedNotifier.new,
);

class FeedNotifier extends AsyncNotifier<List<Post>> {
  ApiClient get _api => ref.read(apiProvider);
  int _readRevision = 0;
  final _likesInFlight = <String>{};
  String? get _userId {
    final auth = ref.read(authProvider);
    return auth is AuthLoggedIn ? auth.user.id : null;
  }

  @override
  Future<List<Post>> build() {
    final userId = ref.watch(
      authProvider.select((auth) => auth is AuthLoggedIn ? auth.user.id : null),
    );
    return userId == null ? Future.value([]) : _fetch();
  }

  Future<List<Post>> _fetch() async {
    final userId = _userId;
    if (userId == null) return [];
    final res = await _api.dio.get('/api/community/posts');
    if (!ref.mounted || userId != _userId) return [];
    return (res.data['posts'] as List)
        .map((e) => Post.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> reload() async {
    final userId = _userId;
    final ticket = ++_readRevision;
    final result = await AsyncValue.guard(_fetch);
    if (ref.mounted && ticket == _readRevision && userId == _userId) {
      state = result;
    }
  }

  Future<void> createPost({required String text, MultipartFile? image}) async {
    final form = FormData.fromMap({
      'text': SproutCore.call<String>('cleanText', text),
      if (image != null) 'image': image,
    });
    await _api.dio.post('/api/community/posts', data: form);
    await reload();
  }

  Future<void> toggleLike(String postId) async {
    final userId = _userId;
    if (userId == null || !_likesInFlight.add(postId)) return;
    final original = state.value?.where((p) => p.id == postId).firstOrNull;
    void display(Map? server) {
      final posts = state.value;
      if (posts == null || original == null) return;
      final next = SproutCore.call<Map>('like', {
        'liked': original.likedByMe,
        'count': original.likesCount,
        'server': server,
      });
      state = AsyncValue.data([
        for (final p in posts)
          p.id == postId
              ? p.copyWith(
                  likesCount: next['likesCount'] as int,
                  likedByMe: next['likedByMe'] as bool,
                )
              : p,
      ]);
    }

    try {
      display(null);
      final response = await _api.dio.post('/api/community/posts/$postId/like');
      if (ref.mounted && _userId == userId) display(response.data as Map);
    } catch (_) {
      if (ref.mounted && _userId == userId && original != null) {
        display({
          'likedByMe': original.likedByMe,
          'likesCount': original.likesCount,
        });
      }
    } finally {
      _likesInFlight.remove(postId);
    }
  }
}

final commentsProvider = FutureProvider.autoDispose
    .family<List<PostComment>, String>((ref, postId) async {
      ref.watch(
        authProvider.select(
          (auth) => auth is AuthLoggedIn ? auth.user.id : null,
        ),
      );
      final api = ref.watch(apiProvider);
      final res = await api.dio.get('/api/community/posts/$postId/comments');
      return (res.data['comments'] as List)
          .map((e) => PostComment.fromJson(e as Map<String, dynamic>))
          .toList();
    });
