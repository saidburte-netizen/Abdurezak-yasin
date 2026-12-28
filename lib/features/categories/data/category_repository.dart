import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/category.dart';

final categoryRepositoryProvider = Provider<CategoryRepository>(
  (ref) => CategoryRepository(ref.watch(supabaseClientProvider)),
);

final categoriesProvider = FutureProvider.autoDispose<List<Category>>(
  (ref) => ref.watch(categoryRepositoryProvider).list(),
);

class CategoryRepository {
  CategoryRepository(this._client);

  final SupabaseClient _client;

  Future<List<Category>> list() async {
    try {
      final rows = await _client
          .from('categories')
          .select('id, name, sort_order, is_active')
          .order('sort_order')
          .order('name');
      return rows.map(Category.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Category> create(CategoryInput input) async {
    try {
      final row = await _client
          .from('categories')
          .insert(input.toMap())
          .select('id, name, sort_order, is_active')
          .single();
      return Category.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Category> update(String id, CategoryInput input) async {
    try {
      final row = await _client
          .from('categories')
          .update(input.toMap())
          .eq('id', id)
          .select('id, name, sort_order, is_active')
          .single();
      return Category.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Category> setActive(String id, bool active) async {
    try {
      final row = await _client
          .from('categories')
          .update({'is_active': active})
          .eq('id', id)
          .select('id, name, sort_order, is_active')
          .single();
      return Category.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
