import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../app_context.dart';
import '../core/db.dart';
import '../core/http.dart';
import '../core/validate.dart';
import '../services/audit.dart';
import 'transaction_routes.dart';

/// Mục 11: Chuyển tiền giữa các ví trong một transaction CSDL nguyên tử.
/// Chuyển tiền chỉ thay đổi số dư 2 ví, không tính vào Thu/Chi/Chênh lệch/Báo cáo/Ngân sách.
class TransferRoutes {
  final AppContext c;
  TransferRoutes(this.c);

  Router get router => Router()
    ..get('/<id>', _get)
    ..post('/', _create)
    ..patch('/<id>', _update)
    ..delete('/<id>', _delete);

  Future<Response> _get(Request req, String id) async {
    requireUuid(id);
    final t = await c.db.one(
      "${TransactionRoutes.selectSql} WHERE t.id = @id AND t.user_id = @u AND t.type = 'transfer'",
      {'id': id, 'u': req.userId},
    );
    if (t == null) throw ApiError.notFound('Không tìm thấy giao dịch chuyển tiền');
    return jsonOk(clean(t));
  }

  Future<Response> _create(Request req) async {
    final f = Fields(await readJson(req));
    final key = f.has('idempotency_key') ? f.uuid('idempotency_key', label: 'Mã chống gửi trùng') : const Uuid().v4();
    final fromId = f.uuid('from_wallet_id', label: 'Ví nguồn');
    final toId = f.uuid('to_wallet_id', label: 'Ví nhận');
    if (fromId == toId) throw ApiError.badRequest('Ví nguồn và ví nhận phải khác nhau', 'same_wallet');
    final amount = f.integer('amount', min: 1, label: 'Số tiền chuyển');
    final occurred =
        f.has('occurred_at') ? TransactionRoutes.checkDate(f.dateTime('occurred_at', label: 'Thời gian')) : DateTime.now().toUtc();
    final note = f.optStr('note', max: 200, label: 'Ghi chú');

    final result = await c.db.tx((s) async {
      // Khóa hai ví theo thứ tự cố định để tránh deadlock khi nhiều yêu cầu chạy song song.
      final ids = [fromId, toId]..sort();
      final locked = <String, Map<String, dynamic>>{};
      for (final wid in ids) {
        locked[wid] = await _lockWallet(s, req.userId, wid, requireActive: true);
      }
      final fromW = locked[fromId]!;
      final toW = locked[toId]!;
      final sameCurrency = (fromW['currency'] ?? 'VND') == (toW['currency'] ?? 'VND');
      final int toAmount;
      if (sameCurrency) {
        if (f.has('to_amount') && f.body['to_amount'] != null) {
          final given = f.integer('to_amount', min: 1, label: 'Số tiền nhận');
          if (given != amount) {
            throw ApiError.badRequest('Hai ví cùng loại tiền tệ thì số tiền nhận phải bằng số tiền chuyển');
          }
          toAmount = given;
        } else {
          toAmount = amount;
        }
      } else {
        if (!f.has('to_amount') || f.body['to_amount'] == null) {
          throw ApiError.badRequest('Vui lòng nhập số tiền nhận cho ví khác loại tiền tệ');
        }
        toAmount = f.integer('to_amount', min: 1, label: 'Số tiền nhận');
      }

      final ins = await s.row(
        'INSERT INTO transactions (user_id, wallet_id, to_wallet_id, category_id, type, amount, to_amount, occurred_at, note, source, idempotency_key) '
        "VALUES (@u, @fw, @tw, NULL, 'transfer', @a, @ta, @o, @n, 'manual', @k) "
        'ON CONFLICT (user_id, idempotency_key) DO NOTHING RETURNING id',
        {
          'u': req.userId,
          'fw': fromId,
          'tw': toId,
          'a': amount,
          'ta': toAmount,
          'o': occurred,
          'n': note,
          'k': key,
        },
      );
      if (ins == null) {
        final old = await s.row(
          'SELECT id FROM transactions WHERE user_id = @u AND idempotency_key = @k',
          {'u': req.userId, 'k': key},
        );
        return {'id': old!['id'], 'duplicate': true, 'warnings': <String>[]};
      }
      final id = ins['id'] as String;
      await s.run('UPDATE wallets SET balance = balance - @a WHERE id = @w', {'a': amount, 'w': fromId});
      await s.run('UPDATE wallets SET balance = balance + @ta WHERE id = @w', {'ta': toAmount, 'w': toId});
      await audit(s, req.userId, 'transfer', id, 'create');
      final warnings = <String>[
        if (amount > (fromW['balance'] as int)) 'over_balance',
      ];
      return {'id': id, 'duplicate': false, 'warnings': warnings};
    });

    final t = await c.db.one('${TransactionRoutes.selectSql} WHERE t.id = @id', {'id': result['id']});
    return jsonOk(
      {...clean(t!), 'warnings': result['warnings'], 'duplicate': result['duplicate']},
      status: result['duplicate'] == true ? 200 : 201,
    );
  }

  Future<Response> _update(Request req, String id) async {
    requireUuid(id);
    final f = Fields(await readJson(req));
    await c.db.tx((s) async {
      final old = await s.row(
        "SELECT * FROM transactions WHERE id = @id AND user_id = @u AND type = 'transfer' AND deleted_at IS NULL FOR UPDATE",
        {'id': id, 'u': req.userId},
      );
      if (old == null) throw ApiError.notFound('Không tìm thấy giao dịch chuyển tiền');

      final oldFrom = old['wallet_id'] as String;
      final oldTo = old['to_wallet_id'] as String;
      final oldAmount = old['amount'] as int;
      final oldToAmount = (old['to_amount'] as int?) ?? oldAmount;

      final fromId = f.has('from_wallet_id') ? f.uuid('from_wallet_id', label: 'Ví nguồn') : oldFrom;
      final toId = f.has('to_wallet_id') ? f.uuid('to_wallet_id', label: 'Ví nhận') : oldTo;
      if (fromId == toId) throw ApiError.badRequest('Ví nguồn và ví nhận phải khác nhau', 'same_wallet');

      final allWalletIds = {oldFrom, oldTo, fromId, toId}.toList()..sort();
      final locked = <String, Map<String, dynamic>>{};
      for (final wid in allWalletIds) {
        final isNewSelection = (wid == fromId && wid != oldFrom) || (wid == toId && wid != oldTo);
        locked[wid] = await _lockWallet(s, req.userId, wid, requireActive: isNewSelection);
      }

      final fromW = locked[fromId]!;
      final toW = locked[toId]!;
      final sameCurrency = (fromW['currency'] ?? 'VND') == (toW['currency'] ?? 'VND');
      final amount = f.has('amount') ? f.integer('amount', min: 1, label: 'Số tiền chuyển') : oldAmount;
      final int toAmount;
      if (sameCurrency) {
        if (f.has('to_amount') && f.body['to_amount'] != null) {
          final given = f.integer('to_amount', min: 1, label: 'Số tiền nhận');
          if (given != amount) {
            throw ApiError.badRequest('Hai ví cùng loại tiền tệ thì số tiền nhận phải bằng số tiền chuyển');
          }
          toAmount = given;
        } else {
          toAmount = amount;
        }
      } else {
        if (f.has('to_amount') && f.body['to_amount'] != null) {
          toAmount = f.integer('to_amount', min: 1, label: 'Số tiền nhận');
        } else if (fromId == oldFrom && toId == oldTo && !f.has('amount')) {
          toAmount = oldToAmount;
        } else {
          throw ApiError.badRequest('Vui lòng nhập số tiền nhận cho ví khác loại tiền tệ');
        }
      }

      final occurred = f.has('occurred_at')
          ? TransactionRoutes.checkDate(f.dateTime('occurred_at', label: 'Thời gian'))
          : old['occurred_at'] as DateTime;
      final note = f.has('note') ? f.optStr('note', max: 200, label: 'Ghi chú') : old['note'] as String?;

      final changed = <String>[
        if (fromId != oldFrom) 'wallet_id',
        if (toId != oldTo) 'to_wallet_id',
        if (amount != oldAmount) 'amount',
        if (toAmount != oldToAmount) 'to_amount',
        if (!occurred.isAtSameMomentAs(old['occurred_at'] as DateTime)) 'occurred_at',
        if (note != old['note']) 'note',
      ];
      if (changed.isEmpty) return;

      // Hoàn tác hai đầu cũ rồi áp dụng hai đầu mới trong cùng một transaction.
      await s.run('UPDATE wallets SET balance = balance + @a WHERE id = @w', {'a': oldAmount, 'w': oldFrom});
      await s.run('UPDATE wallets SET balance = balance - @ta WHERE id = @w', {'ta': oldToAmount, 'w': oldTo});
      await s.run('UPDATE wallets SET balance = balance - @a WHERE id = @w', {'a': amount, 'w': fromId});
      await s.run('UPDATE wallets SET balance = balance + @ta WHERE id = @w', {'ta': toAmount, 'w': toId});

      await s.run(
        'UPDATE transactions SET wallet_id = @fw, to_wallet_id = @tw, amount = @a, to_amount = @ta, occurred_at = @o, note = @n '
        'WHERE id = @id AND user_id = @u',
        {
          'fw': fromId,
          'tw': toId,
          'a': amount,
          'ta': toAmount,
          'o': occurred,
          'n': note,
          'id': id,
          'u': req.userId,
        },
      );
      await audit(s, req.userId, 'transfer', id, 'update', changed);
    });
    return _get(req, id);
  }

  Future<Response> _delete(Request req, String id) async {
    requireUuid(id);
    await c.db.tx((s) => TransactionRoutes.softDeleteTx(s, req.userId, id, onlyTransfer: true));
    return jsonOk({'id': id, 'deleted': true});
  }

  static Future<Map<String, dynamic>> _lockWallet(Session s, String userId, String id,
      {bool requireActive = false}) async {
    final w = await s.row(
      'SELECT id, balance, currency, is_archived FROM wallets WHERE id = @id AND user_id = @u FOR UPDATE',
      {'id': id, 'u': userId},
    );
    if (w == null) throw ApiError.badRequest('Ví không hợp lệ', 'invalid_wallet');
    if (requireActive && w['is_archived'] == true) {
      throw ApiError.badRequest('Ví đã được lưu trữ, hãy chọn ví khác', 'wallet_archived');
    }
    return w;
  }
}
