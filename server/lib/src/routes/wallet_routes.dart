import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../app_context.dart';
import '../core/currencies.dart';
import '../core/db.dart';
import '../core/http.dart';
import '../core/validate.dart';
import '../services/audit.dart';

/// UC04 Quản lý ví. Số dư là kết quả tính từ giao dịch (gồm cả chuyển tiền), không sửa trực tiếp.
class WalletRoutes {
  final AppContext c;
  WalletRoutes(this.c);

  static const types = ['cash', 'bank', 'ewallet'];
  static const _cols =
      'w.id, w.name, w.type, w.balance, w.currency, w.note, w.include_in_total, w.is_archived, w.created_at, w.updated_at';
  static const _selectOne = '''
    SELECT $_cols, cr.rate_hundredths AS exchange_rate_hundredths,
      (SELECT count(*) FROM transactions t WHERE (t.wallet_id = w.id OR t.to_wallet_id = w.id) AND t.deleted_at IS NULL)::int AS tx_count,
      EXISTS (SELECT 1 FROM transactions t WHERE t.wallet_id = w.id OR t.to_wallet_id = w.id) AS has_any_tx
    FROM wallets w
    LEFT JOIN currency_rates cr ON cr.user_id = w.user_id AND cr.currency = w.currency''';

  Router get router => Router()
    ..get('/', _list)
    ..post('/', _create)
    ..patch('/<id>', _update)
    ..post('/<id>/archive', (Request r, String id) => _setArchived(r, id, true))
    ..post('/<id>/unarchive', (Request r, String id) => _setArchived(r, id, false))
    ..post('/<id>/adjust', _adjust)
    ..delete('/<id>', _delete);

  Future<Response> _list(Request req) async {
    final rows = await c.db.q(
      '$_selectOne WHERE w.user_id = @u ORDER BY w.is_archived, w.created_at',
      {'u': req.userId},
    );
    final rateRows = await c.db.q(
      'SELECT currency, rate_hundredths FROM currency_rates WHERE user_id = @u',
      {'u': req.userId},
    );
    final rates = <String, int>{
      for (final r in rateRows) r['currency'] as String: r['rate_hundredths'] as int,
    };
    var total = 0;
    var approx = false;
    for (final w in rows) {
      if (w['is_archived'] == true || w['include_in_total'] != true) continue;
      final cur = (w['currency'] as String?) ?? 'VND';
      if (cur != 'VND') approx = true;
      total += convertMinorToVnd(w['balance'] as int, cur, rates[cur]);
    }
    return jsonOk({
      'items': rows.map(clean).toList(),
      'total_balance': total,
      'total_approx': approx,
      'rates': rates,
    });
  }

  Future<Response> _create(Request req) async {
    final f = Fields(await readJson(req));
    final name = f.str('name', max: 50, label: 'Tên ví', noAngle: true);
    final type = f.oneOf('type', types, label: 'Loại ví');
    final currency = f.has('currency') ? f.str('currency', min: 3, max: 3, label: 'Đơn vị tiền tệ').toUpperCase() : 'VND';
    if (!isSupportedCurrency(currency)) throw ApiError.badRequest('Đơn vị tiền tệ không hợp lệ');
    final rateHundredths = currency == 'VND'
        ? null
        : (f.has('exchange_rate_hundredths')
            ? f.integer('exchange_rate_hundredths', min: 1, label: 'Tỷ giá')
            : null);
    final initial = f.has('initial_balance') ? f.integer('initial_balance', label: 'Số dư ban đầu') : 0;
    final note = f.optStr('note', max: 200, label: 'Ghi chú') ?? '';
    final includeInTotal = f.has('include_in_total') ? f.boolean('include_in_total') : true;

    final w = await c.db.tx((s) async {
      await _ensureNameFree(s, req.userId, name);
      if (currency != 'VND') {
        var effRate = rateHundredths;
        if (effRate == null) {
          final existing = await s.row(
            'SELECT rate_hundredths FROM currency_rates WHERE user_id = @u AND currency = @c',
            {'u': req.userId, 'c': currency},
          );
          effRate = existing?['rate_hundredths'] as int?;
        }
        if (effRate == null || effRate <= 0) {
          throw ApiError.badRequest('Vui lòng nhập tỷ giá quy đổi cho $currency');
        }
        await _upsertRate(s, req.userId, currency, effRate);
      }
      final ins = await s.row(
        'INSERT INTO wallets (user_id, name, type, currency, note, include_in_total) '
        'VALUES (@u, @n, @t, @c, @note, @inc) RETURNING id',
        {'u': req.userId, 'n': name, 't': type, 'c': currency, 'note': note, 'inc': includeInTotal},
      );
      final id = ins!['id'] as String;
      await audit(s, req.userId, 'wallet', id, 'create');
      if (initial > 0) {
        // Ghi giao dịch "Số dư ban đầu" để số dư luôn là kết quả tính từ giao dịch (3.1).
        await systemTx(s, req.userId, id, 'income', initial, 'Số dư ban đầu');
      }
      return s.row('$_selectOne WHERE w.id = @id', {'id': id});
    });
    return jsonOk(clean(w!), status: 201);
  }

  Future<Response> _update(Request req, String id) async {
    requireUuid(id);
    final f = Fields(await readJson(req));
    if (f.has('balance')) throw ApiError.badRequest('Không sửa trực tiếp số dư, hãy dùng điều chỉnh số dư');

    final w = await c.db.tx((s) async {
      final cur = await _own(s, req.userId, id, lock: true);
      final fields = <String>[];
      var name = cur['name'] as String;
      var type = cur['type'] as String;
      var currency = (cur['currency'] as String?) ?? 'VND';
      var note = (cur['note'] as String?) ?? '';
      var includeInTotal = cur['include_in_total'] != false;

      if (f.has('name')) {
        name = f.str('name', max: 50, label: 'Tên ví', noAngle: true);
        if (name.toLowerCase() != (cur['name'] as String).toLowerCase()) {
          await _ensureNameFree(s, req.userId, name, exceptId: id);
        }
        if (name != cur['name']) fields.add('name');
      }
      if (f.has('type')) {
        type = f.oneOf('type', types, label: 'Loại ví');
        if (type != cur['type']) fields.add('type');
      }
      if (f.has('currency')) {
        final nextCur = f.str('currency', min: 3, max: 3, label: 'Đơn vị tiền tệ').toUpperCase();
        if (!isSupportedCurrency(nextCur)) throw ApiError.badRequest('Đơn vị tiền tệ không hợp lệ');
        if (nextCur != currency) {
          final used = await s.row(
            'SELECT 1 FROM transactions WHERE wallet_id = @id OR to_wallet_id = @id LIMIT 1',
            {'id': id},
          );
          if (used != null || (cur['balance'] as int) != 0) {
            throw ApiError.conflict(
              'Không thể đổi đơn vị tiền tệ khi ví đã có giao dịch hoặc số dư khác 0',
              'currency_locked',
            );
          }
          currency = nextCur;
          fields.add('currency');
        }
      }
      if (currency != 'VND') {
        if (f.has('exchange_rate_hundredths')) {
          final rate = f.integer('exchange_rate_hundredths', min: 1, label: 'Tỷ giá');
          await _upsertRate(s, req.userId, currency, rate);
        } else {
          final existing = await s.row(
            'SELECT rate_hundredths FROM currency_rates WHERE user_id = @u AND currency = @c',
            {'u': req.userId, 'c': currency},
          );
          if (existing == null) {
            throw ApiError.badRequest('Vui lòng nhập tỷ giá quy đổi cho $currency');
          }
        }
      }
      if (f.has('note')) {
        note = f.optStr('note', max: 200, label: 'Ghi chú') ?? '';
        if (note != cur['note']) fields.add('note');
      }
      if (f.has('include_in_total')) {
        includeInTotal = f.boolean('include_in_total');
        if (includeInTotal != cur['include_in_total']) fields.add('include_in_total');
      }

      await s.run(
        'UPDATE wallets SET name = @n, type = @t, currency = @c, note = @note, include_in_total = @inc '
        'WHERE id = @id AND user_id = @u',
        {'n': name, 't': type, 'c': currency, 'note': note, 'inc': includeInTotal, 'id': id, 'u': req.userId},
      );
      if (fields.isNotEmpty) await audit(s, req.userId, 'wallet', id, 'update', fields);
      return s.row('$_selectOne WHERE w.id = @id', {'id': id});
    });
    return jsonOk(clean(w!));
  }

  Future<Response> _setArchived(Request req, String id, bool archived) async {
    requireUuid(id);
    final w = await c.db.tx((s) async {
      await s.run('SELECT 1 FROM wallets WHERE user_id = @u FOR UPDATE', {'u': req.userId});
      final cur = await _own(s, req.userId, id);
      if (archived && cur['is_archived'] != true) {
        final active = await s.row(
            'SELECT count(*)::int AS n FROM wallets WHERE user_id = @u AND NOT is_archived', {'u': req.userId});
        if ((active!['n'] as int) <= 1) {
          throw ApiError.conflict('Phải giữ lại ít nhất một ví đang dùng', 'last_wallet');
        }
      }
      await s.run(
        'UPDATE wallets SET is_archived = @a WHERE id = @id AND user_id = @u',
        {'a': archived, 'id': id, 'u': req.userId},
      );
      await audit(s, req.userId, 'wallet', id, 'update', ['is_archived']);
      return s.row('$_selectOne WHERE w.id = @id', {'id': id});
    });
    return jsonOk(clean(w!));
  }

  /// Điều chỉnh số dư: tạo giao dịch hệ thống bằng phần chênh lệch.
  Future<Response> _adjust(Request req, String id) async {
    requireUuid(id);
    final f = Fields(await readJson(req));
    final target = f.integer('balance', min: -maxAmount, label: 'Số dư thực tế');
    final w = await c.db.tx((s) async {
      final cur = await _own(s, req.userId, id, lock: true);
      final diff = target - (cur['balance'] as int);
      if (diff.abs() > maxAmount) {
        throw ApiError.badRequest('Mỗi lần điều chỉnh, số dư chỉ được chênh tối đa ${moneyText(maxAmount)}');
      }
      if (diff != 0) {
        await systemTx(s, req.userId, id, diff > 0 ? 'income' : 'expense', diff.abs(), 'Điều chỉnh số dư');
      }
      return s.row('$_selectOne WHERE w.id = @id', {'id': id});
    });
    return jsonOk(clean(w!));
  }

  /// Chỉ xóa được ví chưa từng có giao dịch (kể cả chuyển tiền) và không phải ví đang dùng cuối cùng.
  Future<Response> _delete(Request req, String id) async {
    requireUuid(id);
    await c.db.tx((s) async {
      await s.run('SELECT 1 FROM wallets WHERE user_id = @u FOR UPDATE', {'u': req.userId});
      final cur = await _own(s, req.userId, id);
      final used = await s.row(
        'SELECT 1 FROM transactions WHERE wallet_id = @id OR to_wallet_id = @id LIMIT 1',
        {'id': id},
      );
      if (used != null) {
        throw ApiError.conflict('Ví đã có giao dịch, hãy lưu trữ thay vì xóa', 'wallet_has_transactions');
      }
      if (cur['is_archived'] != true) {
        final active = await s.row(
            'SELECT count(*)::int AS n FROM wallets WHERE user_id = @u AND NOT is_archived', {'u': req.userId});
        if ((active!['n'] as int) <= 1) {
          throw ApiError.conflict('Không thể xóa ví cuối cùng', 'last_wallet');
        }
      }
      await s.run('DELETE FROM wallets WHERE id = @id AND user_id = @u', {'id': id, 'u': req.userId});
      await audit(s, req.userId, 'wallet', id, 'delete');
    });
    return noContent();
  }

  Future<Map<String, dynamic>> _own(Session s, String userId, String id, {bool lock = false}) async {
    final w = await s.row(
      'SELECT id, name, type, balance, currency, note, include_in_total, is_archived '
      'FROM wallets WHERE id = @id AND user_id = @u${lock ? ' FOR UPDATE' : ''}',
      {'id': id, 'u': userId},
    );
    if (w == null) throw ApiError.notFound('Không tìm thấy ví');
    return w;
  }

  Future<void> _ensureNameFree(Session s, String userId, String name, {String? exceptId}) async {
    final r = await s.row(
      'SELECT 1 FROM wallets WHERE user_id = @u AND lower(name) = lower(@n) AND (@ex::uuid IS NULL OR id <> @ex::uuid)',
      {'u': userId, 'n': name, 'ex': exceptId},
    );
    if (r != null) throw ApiError.conflict('Tên ví đã tồn tại', 'duplicate_name');
  }

  Future<void> _upsertRate(Session s, String userId, String currency, int rateHundredths) async {
    await s.run(
      'INSERT INTO currency_rates (user_id, currency, rate_hundredths) VALUES (@u, @c, @r) '
      'ON CONFLICT (user_id, currency) DO UPDATE SET rate_hundredths = EXCLUDED.rate_hundredths, updated_at = now()',
      {'u': userId, 'c': currency, 'r': rateHundredths},
    );
  }

  static Future<void> systemTx(Session s, String userId, String walletId, String type, int amount, String note) async {
    final cat = await s.row(
        'SELECT id FROM categories WHERE user_id = @u AND type = @t AND is_default '
        "AND name = CASE WHEN @t = 'income' THEN 'Thu khác' ELSE 'Chi khác' END",
        {'u': userId, 't': type});
    final catId = cat?['id'] ??
        (await s.row(
            'SELECT id FROM categories WHERE user_id = @u AND type = @t ORDER BY is_default DESC, created_at LIMIT 1',
            {'u': userId, 't': type}))!['id'];
    final tx = await s.row(
        "INSERT INTO transactions (user_id, wallet_id, category_id, type, amount, note, source, idempotency_key) "
        "VALUES (@u, @w, @c, @t, @a, @n, 'system', @k) RETURNING id",
        {'u': userId, 'w': walletId, 'c': catId, 't': type, 'a': amount, 'n': note, 'k': const Uuid().v4()});
    await s.run(
        'UPDATE wallets SET balance = balance + @d WHERE id = @w',
        {'d': type == 'income' ? amount : -amount, 'w': walletId});
    await audit(s, userId, 'transaction', tx!['id'] as String, 'create');
  }
}
