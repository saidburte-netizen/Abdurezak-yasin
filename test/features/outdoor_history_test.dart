import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:alfiya/core/widgets/record_menu.dart';
import 'package:alfiya/features/history/domain/history_entry.dart';
import 'package:alfiya/features/outdoor/data/outdoor_export.dart';
import 'package:alfiya/features/outdoor/domain/outdoor.dart';

void main() {
  group('Outdoor shop model', () {
    test('balance = opening + deliveries - payments', () {
      final shop = OutdoorShopSummary.fromMap({
        'id': 's1',
        'name': 'Kera Mini Market',
        'opening_balance': '100.00',
        'delivered': '430.00',
        'paid': '200.00',
      });
      expect(shop.balance, 330);
      expect(shop.balanceOwed, 330);
      expect(shop.advance, 0);
    });

    test('advance is kept separate when balance goes below zero', () {
      final shop = OutdoorShopSummary.fromMap({
        'id': 's1',
        'name': 'Kera Mini Market',
        'opening_balance': '100.00',
        'delivered': '430.00',
        'paid': '600.00',
      });
      expect(shop.balance, -70);
      expect(shop.balanceOwed, 0);
      expect(shop.advance, 70);
    });

    test('server totals win when present', () {
      final shop = OutdoorShopSummary.fromMap({
        'id': 's1',
        'name': 'Shop',
        'opening_balance': '0',
        'delivered': '0',
        'paid': '0',
        'balance': '-15.5',
        'advance': '15.5',
        'balance_owed': '0',
      });
      expect(shop.balance, -15.5);
      expect(shop.advance, 15.5);
      expect(shop.balanceOwed, 0);
    });

    test('delivery reads nested RPC result with items and total', () {
      final delivery = OutdoorDelivery.fromRpc({
        'delivery': {
          'id': 'd1',
          'shop_id': 's1',
          'business_date': '2026-12-30',
          'total': 430,
          'note': 'Morning drop',
        },
        'items': [
          {
            'category_name': 'Bread',
            'product_id': 'p1',
            'price_tag': 'White bread',
            'unit': 'loaf',
            'quantity': 10,
            'unit_price': 18,
            'line_total': 180,
          },
          {
            'category_name': 'Cake',
            'product_id': 'p2',
            'price_tag': 'Chocolate cake',
            'unit': 'piece',
            'quantity': 5,
            'unit_price': 50,
            'line_total': 250,
          },
        ],
        'already_exists': true,
      });
      expect(delivery.id, 'd1');
      expect(delivery.total, 430);
      expect(delivery.items.length, 2);
      expect(delivery.items.first.priceTag, 'White bread');
      expect(delivery.items.first.quantity, 10);
      expect(delivery.alreadyExists, isTrue);
    });

    test('payment reads method and reference', () {
      final payment = OutdoorPayment.fromMap({
        'id': 'pay1',
        'shop_id': 's1',
        'business_date': '2026-12-30',
        'amount': '150.00',
        'method': 'telebirr',
        'reference': 'TB-7781',
      });
      expect(payment.amount, 150);
      expect(payment.method, OutdoorMethod.telebirr);
      expect(payment.reference, 'TB-7781');
      expect(OutdoorMethod.fromDb('card'), OutdoorMethod.cash);
    });

    test('statement keeps running balance for each entry', () {
      final statement = OutdoorStatement.fromMap({
        'shop': {'id': 's1', 'name': 'Kera Mini Market'},
        'opening_balance': 100,
        'delivered': 430,
        'paid': 200,
        'balance': 330,
        'balance_owed': 330,
        'advance': 0,
        'entries': [
          {
            'id': 'd1',
            'kind': 'delivery',
            'business_date': '2026-12-30',
            'description': 'White bread 10 x 18.00',
            'amount': 430,
            'running_balance': 530,
          },
          {
            'id': 'p1',
            'kind': 'payment',
            'business_date': '2026-12-30',
            'description': 'Payment',
            'amount': 150,
            'method': 'cash',
            'reference': 'First payment',
            'running_balance': 380,
          },
        ],
      });
      expect(statement.shop.name, 'Kera Mini Market');
      expect(statement.entries.length, 2);
      expect(statement.entries.first.isDelivery, isTrue);
      expect(statement.entries.first.runningBalance, 530);
      expect(statement.entries.last.isDelivery, isFalse);
      expect(statement.entries.last.method, OutdoorMethod.cash);
      expect(statement.entries.last.runningBalance, 380);
      expect(statement.balance, 330);
      expect(statement.advance, 0);
    });

    test('report reads summary, per shop, per day and entries', () {
      final report = OutdoorReport.fromMap({
        'from': '2026-12-01',
        'to': '2026-12-30',
        'shop_id': null,
        'summary': {
          'opening_balance': 100,
          'delivered': 430,
          'paid': 600,
          'balance': -70,
          'balance_owed': 0,
          'advance': 70,
        },
        'by_shop': [
          {
            'id': 's1',
            'name': 'Kera Mini Market',
            'opening_balance': 100,
            'delivered': 430,
            'paid': 600,
            'balance': -70,
            'balance_owed': 0,
            'advance': 70,
          },
        ],
        'by_day': [
          {'date': '2026-12-30', 'delivered': 430, 'paid': 600},
        ],
        'entries': [
          {
            'id': 'd1',
            'kind': 'delivery',
            'shop_id': 's1',
            'shop_name': 'Kera Mini Market',
            'business_date': '2026-12-30',
            'amount': 430,
            'description': 'White bread x 10',
          },
          {
            'id': 'p1',
            'kind': 'payment',
            'shop_id': 's1',
            'shop_name': 'Kera Mini Market',
            'business_date': '2026-12-30',
            'amount': 400,
            'description': 'Payment',
            'method': 'bank',
            'reference': 'CBE transfer',
          },
        ],
      });
      expect(report.summary.delivered, 430);
      expect(report.summary.paid, 600);
      expect(report.summary.balanceOwed, 0);
      expect(report.summary.advance, 70);
      expect(report.byShop.single.name, 'Kera Mini Market');
      expect(report.byDay.single.date, DateTime(2026, 12, 30));
      expect(report.entries.length, 2);
      expect(report.entries.first.isDelivery, isTrue);
      expect(report.entries.last.method, OutdoorMethod.bank);
    });
  });

  group('Outdoor CSV export', () {
    OutdoorReport buildReport() => OutdoorReport.fromMap({
      'from': '2026-12-01',
      'to': '2026-12-30',
      'summary': {
        'opening_balance': 100,
        'delivered': 430,
        'paid': 600,
        'balance': -70,
        'balance_owed': 0,
        'advance': 70,
      },
      'by_shop': [
        {
          'id': 's1',
          'name': 'Kera, "Mini" Market',
          'opening_balance': 100,
          'delivered': 430,
          'paid': 600,
          'balance': -70,
          'balance_owed': 0,
          'advance': 70,
        },
      ],
      'by_day': [
        {'date': '2026-12-30', 'delivered': 430, 'paid': 600},
      ],
      'entries': [
        {
          'id': 'd1',
          'kind': 'delivery',
          'shop_id': 's1',
          'shop_name': 'Kera, "Mini" Market',
          'business_date': '2026-12-30',
          'amount': 430,
          'description': 'White bread 10 x 18.00',
        },
        {
          'id': 'p1',
          'kind': 'payment',
          'shop_id': 's1',
          'shop_name': 'Kera, "Mini" Market',
          'business_date': '2026-12-30',
          'amount': 400,
          'description': 'Payment',
          'method': 'bank',
          'reference': 'CBE transfer',
        },
      ],
    });

    test('report CSV has outdoor totals and escapes commas and quotes', () {
      final csv = OutdoorExport.reportCsv(buildReport());
      expect(csv, contains('Outdoor shops report,2026-12-01 to 2026-12-30'));
      expect(csv, contains('Delivered,430.00'));
      expect(csv, contains('Paid,600.00'));
      expect(csv, contains('Balance owed,0.00'));
      expect(csv, contains('Advance payment,70.00'));
      expect(csv, contains('"Kera, ""Mini"" Market"'));
      expect(csv, contains('2026-12-30,"Kera, ""Mini"" Market",Delivery'));
      expect(csv, isNot(contains('sales')));
    });

    test('statement CSV lists each entry with running balance', () {
      final statement = OutdoorStatement.fromMap({
        'shop': {'id': 's1', 'name': 'Kera Mini Market'},
        'opening_balance': 100,
        'delivered': 430,
        'paid': 600,
        'balance': -70,
        'balance_owed': 0,
        'advance': 70,
        'entries': [
          {
            'id': 'd1',
            'kind': 'delivery',
            'business_date': '2026-12-30',
            'description': 'White bread 10 x 18.00',
            'amount': 430,
            'running_balance': 530,
          },
          {
            'id': 'p1',
            'kind': 'payment',
            'business_date': '2026-12-30',
            'description': 'Payment',
            'amount': 400,
            'method': 'bank',
            'reference': 'CBE transfer',
            'running_balance': 130,
          },
        ],
      });
      final csv = OutdoorExport.statementCsv(statement);
      expect(csv, contains('Statement,Kera Mini Market'));
      expect(csv, contains('Opening balance,100.00'));
      expect(
        csv,
        contains('2026-12-30,Delivery,White bread 10 x 18.00,,,430.00,530.00'),
      );
      expect(
        csv,
        contains('2026-12-30,Payment,Payment,Bank,CBE transfer,400.00,130.00'),
      );
      expect(csv, contains('Advance payment,70.00'));
    });
  });

  group('History entry', () {
    test('delete entry shows who, when and why', () {
      final entry = HistoryEntry.fromMap({
        'id': 12,
        'entity_type': 'outdoor_payment',
        'entity_id': 'f3000000-0000-4000-8000-000000000005',
        'action': 'delete',
        'old_values': {'amount': '400.00', 'deleted_at': null},
        'new_values': {
          'amount': '400.00',
          'deleted_at': '2026-12-30T10:00:00Z',
        },
        'reason': 'Wrong shop payment',
        'actor_name': 'Alfiya Admin',
        'created_at': '2026-12-30T10:00:00Z',
      });
      expect(entry.isDelete, isTrue);
      expect(entry.entityLabel, 'Outdoor payment');
      expect(entry.actionLabel, 'Deleted');
      expect(entry.reason, 'Wrong shop payment');
      expect(entry.actorName, 'Alfiya Admin');
      expect(entry.recordName, '400.00');
      expect(entry.changeSummary, isNull);
      expect(HistoryEntity.label('sale'), 'Receipt / sale');
      expect(HistoryEntity.label('money_entry'), 'Expense / income');
    });

    test('edit entry shows old and new values', () {
      final entry = HistoryEntry.fromMap({
        'id': 13,
        'entity_type': 'sale',
        'entity_id': 'f4000000-0000-4000-8000-000000000002',
        'action': 'edit',
        'old_values': {
          'receipt_number': 'R-261230-AAAA-0002',
          'total': '330.00',
        },
        'new_values': {
          'receipt_number': 'R-261230-AAAA-0002',
          'total': '280.00',
        },
        'reason': 'Customer changed order',
        'actor_id': 'admin-id',
        'actor_name': 'Alfiya Admin',
        'created_at': '2026-12-30T10:05:00Z',
      });
      expect(entry.isDelete, isFalse);
      expect(entry.actionLabel, 'Edited');
      expect(entry.recordName, 'R-261230-AAAA-0002');
      expect(entry.changeSummary, contains('total: 330.00 -> 280.00'));
    });

    test('restore entry reads the new state', () {
      final entry = HistoryEntry.fromMap({
        'id': 14,
        'entity_type': 'category',
        'entity_id': 'f1000000-0000-4000-8000-000000000001',
        'action': 'restore',
        'old_values': {'name': 'TestCat', 'deleted_at': '2026-12-30T10:00:00Z'},
        'new_values': {'name': 'TestCat', 'deleted_at': null},
        'reason': 'Restored from History',
        'actor_name': 'Alfiya Admin',
        'created_at': '2026-12-30T10:10:00Z',
      });
      expect(entry.actionLabel, 'Restored');
      expect(entry.entityLabel, 'Category');
      expect(entry.recordName, 'TestCat');
      expect(entry.changeSummary, isNull);
    });
  });

  group('Admin three-dot menu', () {
    testWidgets('menu offers Edit and Delete and calls the right action', (
      tester,
    ) async {
      var edited = 0;
      var deleted = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecordMenuButton(
              menuKey: const Key('row_menu'),
              onEdit: () => edited++,
              onDelete: () => deleted++,
            ),
          ),
        ),
      );
      expect(find.byTooltip('More actions'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Delete'), findsNothing);

      await tester.tap(find.byKey(const Key('row_menu')));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(edited, 1);
      expect(deleted, 0);

      await tester.tap(find.byKey(const Key('row_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(deleted, 1);
    });

    testWidgets('delete dialog needs a short reason before confirm', (
      tester,
    ) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDeleteReasonDialog(
                    context,
                    title: 'Delete this receipt?',
                    message: 'Stock goes back and totals change.',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this receipt?'), findsOneWidget);
      expect(find.text('Stock goes back and totals change.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('delete_reason_confirm')));
      await tester.pumpAndSettle();
      expect(
        find.text('Write a reason with 3 characters or more.'),
        findsOneWidget,
      );
      expect(result, isNull);

      await tester.enterText(
        find.byKey(const Key('delete_reason_field')),
        '  Wrong order  ',
      );
      await tester.tap(find.byKey(const Key('delete_reason_confirm')));
      await tester.pumpAndSettle();
      expect(result, 'Wrong order');
    });

    testWidgets('delete dialog cancel returns nothing', (tester) async {
      String? result = 'not called';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDeleteReasonDialog(
                    context,
                    title: 'Delete this shop?',
                    message: 'It leaves lists and totals.',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });
  });
}
