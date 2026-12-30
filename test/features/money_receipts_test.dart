import 'package:alfiya/features/money/domain/money_entry.dart';
import 'package:alfiya/features/printing/domain/receipt_data.dart';
import 'package:alfiya/features/reports/data/report_export.dart';
import 'package:alfiya/features/reports/domain/admin_report.dart';
import 'package:alfiya/features/reports/domain/dashboard_snapshot.dart';
import 'package:alfiya/features/reports/domain/day_report.dart';
import 'package:alfiya/features/sales/domain/sale.dart';
import 'package:alfiya/features/settings/domain/shop_settings.dart';
import 'package:alfiya/features/shops/domain/shop.dart';
import 'package:flutter_test/flutter_test.dart';

const _oldSettings = ShopSettings(
  brandName: 'Alfiya Old Brand',
  logoUrl: 'https://example.test/old-logo.png',
  address: 'Old address',
  phone: '+251 900 000 000',
  tin: '1111111111',
  receiptFooter: 'Old footer',
  currency: 'ETB',
  taxEnabled: true,
  taxRate: 15,
);

const _newSettings = ShopSettings(
  brandName: 'Alfiya New Brand',
  logoUrl: 'https://example.test/new-logo.png',
  address: 'New address',
  phone: '+251 911 111 111',
  tin: '2222222222',
  receiptFooter: 'New footer',
  currency: 'USD',
  taxEnabled: false,
  taxRate: 0,
);

const _oldShop = Shop(
  id: 'shop-1',
  name: 'Old shop name',
  address: 'Old shop address',
  phone: '0911000000',
  isActive: true,
);

const _newShop = Shop(
  id: 'shop-1',
  name: 'New shop name',
  address: 'New shop address',
  phone: '0922000000',
  isActive: true,
);

SaleWithItems _sale({Map<String, dynamic>? snapshot}) => SaleWithItems(
  sale: Sale(
    id: 'sale-1',
    receiptNumber: 'R-261229-AAAA-0001',
    shopId: 'shop-1',
    cashierId: 'cashier-1',
    isVoided: false,
    subtotal: 100,
    discountAmount: 5,
    taxAmount: 9.5,
    total: 104.5,
    paymentMethod: PaymentMethod.telebirr,
    paymentReference: 'TB-7788',
    paymentPhotoPath: 'cashier-1/sale-1.jpg',
    cashReceived: 0,
    changeAmount: 0,
    businessDate: DateTime(2026, 12, 29),
    createdAt: DateTime.utc(2026, 12, 29, 8),
    voidedAt: null,
    voidReason: null,
    cashierName: 'Sara Bekele',
    shopName: 'Old shop name',
    receiptSnapshot: snapshot,
  ),
  items: const [
    SaleItem(
      productId: 'pt-1',
      productName: 'Bread 20 ETB',
      categoryName: 'Bread',
      unit: 'piece',
      quantity: 2,
      unitPrice: 20,
      lineTotal: 40,
    ),
  ],
);

Map<String, dynamic> _snapshotMap() => {
  'brand_name': 'Alfiya Old Brand',
  'logo_url': 'https://example.test/old-logo.png',
  'address': 'Old address',
  'phone': '+251 900 000 000',
  'tin': '1111111111',
  'receipt_footer': 'Old footer',
  'currency': 'ETB',
  'tax_enabled': true,
  'tax_rate': 15,
  'shop_name': 'Old shop name',
  'shop_address': 'Old shop address',
  'shop_phone': '0911000000',
  'cashier_name': 'Sara Bekele',
  'receipt_number': 'R-261229-AAAA-0001',
  'created_at': '2026-12-29T08:00:00Z',
  'payment_method': 'telebirr',
  'payment_reference': 'TB-7788',
  'payment_photo_path': 'cashier-1/sale-1.jpg',
  'subtotal': 100,
  'discount_amount': 5,
  'tax_amount': 9.5,
  'total': 104.5,
  'cash_received': 0,
  'change_amount': 0,
  'lines': [
    {
      'name': 'Bread 20 ETB',
      'category_name': 'Bread',
      'unit': 'piece',
      'quantity': 2,
      'unit_price': 20,
      'line_total': 40,
    },
  ],
};

Map<String, dynamic> _entryMap({
  String type = 'expense',
  String status = 'active',
}) => {
  'id': 'entry-1',
  'shop_id': 'shop-1',
  'recorded_by': 'cashier-1',
  'recorded_by_name': 'Sara Bekele',
  'entry_type': type,
  'amount': 30,
  'reason': 'Gas',
  'paid_by': 'cash',
  'status': status,
  'business_date': '2026-12-29',
  'recorded_at': '2026-12-29T09:15:00Z',
  'voided_at': status == 'voided' ? '2026-12-29T10:00:00Z' : null,
  'void_reason': status == 'voided' ? 'Wrong amount' : null,
};

void main() {
  test('money entry parses type, paid by, voided mark and totals helper', () {
    final cashIncome = MoneyEntry.fromMap(
      _entryMap(type: 'income', status: 'voided'),
    );
    expect(cashIncome.entryType, MoneyEntryType.income);
    expect(cashIncome.paidBy, MoneyPaidBy.cash);
    expect(cashIncome.isVoided, isTrue);
    expect(cashIncome.isActive, isFalse);
    expect(cashIncome.voidReason, 'Wrong amount');
    expect(cashIncome.recordedByName, 'Sara Bekele');
    expect(cashIncome.amountCents, 3000);

    final telebirr = MoneyEntry.fromMap({
      ..._entryMap(),
      'paid_by': 'telebirr',
    });
    expect(telebirr.paidBy, MoneyPaidBy.telebirr);
    expect(telebirr.isActive, isTrue);
    expect(MoneyPaidBy.fromDb('bank').label, 'Bank');
  });

  test(
    'receipt uses the saved snapshot and ignores later settings changes',
    () {
      final receipt = ReceiptData.fromSale(
        sale: _sale(snapshot: _snapshotMap()),
        settings: _newSettings,
        shop: _newShop,
        cashierName: 'Another Cashier',
      );
      expect(receipt.brandName, 'Alfiya Old Brand');
      expect(receipt.logoUrl, 'https://example.test/old-logo.png');
      expect(receipt.address, 'Old address');
      expect(receipt.phone, '+251 900 000 000');
      expect(receipt.tin, '1111111111');
      expect(receipt.footer, 'Old footer');
      expect(receipt.currency, 'ETB');
      expect(receipt.shopName, 'Old shop name');
      expect(receipt.shopAddress, 'Old shop address');
      expect(receipt.shopPhone, '0911000000');
      expect(receipt.cashierName, 'Sara Bekele');
      expect(receipt.receiptNumber, 'R-261229-AAAA-0001');
      expect(receipt.lines.single.name, 'Bread 20 ETB');
      expect(receipt.lines.single.qtyMilli, 2000);
      expect(receipt.subtotalCents, 10000);
      expect(receipt.discountCents, 500);
      expect(receipt.taxCents, 950);
      expect(receipt.totalCents, 10450);
      expect(receipt.paymentLabel, 'Telebirr');
      expect(receipt.paymentReference, 'TB-7788');
      expect(receipt.paymentPhotoPath, 'cashier-1/sale-1.jpg');
      expect(receipt.isCopy, isFalse);
    },
  );

  test('reprint copy keeps the old snapshot values and is marked COPY', () {
    final copy = ReceiptData.fromSale(
      sale: _sale(snapshot: _snapshotMap()),
      settings: _newSettings,
      shop: _newShop,
      cashierName: 'Another Cashier',
      isCopy: true,
    );
    expect(copy.isCopy, isTrue);
    expect(copy.brandName, 'Alfiya Old Brand');
    expect(copy.shopAddress, 'Old shop address');
    expect(copy.cashierName, 'Sara Bekele');
    expect(copy.paymentPhotoPath, 'cashier-1/sale-1.jpg');
  });

  test('old sale without a snapshot falls back to stored data', () {
    final receipt = ReceiptData.fromSale(
      sale: _sale(),
      settings: _oldSettings,
      shop: _oldShop,
      cashierName: 'Sara Bekele',
    );
    expect(receipt.brandName, 'Alfiya Old Brand');
    expect(receipt.shopName, 'Old shop name');
    expect(receipt.shopAddress, 'Old shop address');
    expect(receipt.cashierName, 'Sara Bekele');
    expect(receipt.lines.single.lineTotalCents, 4000);
    expect(receipt.totalCents, 10450);
  });

  test(
    'day report expected cash and net result use money entries correctly',
    () {
      final report = DayReport.fromMap({
        'shop_id': 'shop-1',
        'shop_name': 'Main shop',
        'business_date': '2026-12-29',
        'sales_count': 2,
        'total': 300,
        'cash_total': 200,
        'bank_total': 50,
        'telebirr_total': 50,
        'transfer_total': 100,
        'income_total': 90,
        'expense_total': 40,
        'cash_income': 50,
        'cash_expense': 15,
        'expected_cash': 235,
        'net_result': 350,
        'items_sold': 4,
        'items': const [],
        'entries': [_entryMap(type: 'income'), _entryMap(status: 'voided')],
        'counted_cash': 0,
        'difference': 0,
      });
      expect(report.expectedCash, 235);
      expect(report.netResult, 350);
      expect(report.entries.length, 2);
      expect(report.entries.last.isVoided, isTrue);

      final csv = ReportExport.dayReportCsv(report);
      expect(csv, contains('Extra income,90.00'));
      expect(csv, contains('Expenses,40.00'));
      expect(csv, contains('Net result,350.00'));
      expect(csv, contains('Cash income,50.00'));
      expect(csv, contains('Cash expenses,15.00'));
      expect(csv, contains('Expenses and extra income entries'));
      expect(csv, contains('Gas'));
      expect(csv, contains('VOIDED'));
    },
  );

  test('day report computes expected cash when the field is missing', () {
    final report = DayReport.fromMap({
      'shop_id': 'shop-1',
      'business_date': '2026-12-29',
      'total': 100,
      'cash_total': 120,
      'income_total': 40,
      'expense_total': 10,
      'cash_income': 30,
      'cash_expense': 10,
      'entries': const [],
      'items': const [],
    });
    expect(report.expectedCash, 140);
    expect(report.netResult, 130);
  });

  test('admin report includes income, expenses, net result and entries', () {
    final report = AdminReport.fromMap({
      'from': '2026-12-01',
      'to': '2026-12-29',
      'summary': {
        'sales_count': 2,
        'total': 300,
        'cash_total': 200,
        'income_total': 90,
        'expense_total': 40,
        'net_result': 350,
        'cash_income': 50,
        'cash_expense': 15,
      },
      'by_cashier': const [],
      'by_shop': const [],
      'by_day': [
        {
          'date': '2026-12-29',
          'sales_count': 2,
          'total': 300,
          'income_total': 90,
          'expense_total': 40,
          'net_result': 350,
        },
      ],
      'by_price_tag': const [],
      'entries': [_entryMap()],
    });
    expect(report.summary.incomeTotal, 90);
    expect(report.summary.expenseTotal, 40);
    expect(report.summary.netResult, 350);
    expect(report.byDay.single.incomeTotal, 90);
    expect(report.entries.single.reason, 'Gas');
    final csv = ReportExport.adminReportCsv(report);
    expect(csv, contains('Extra income,90.00'));
    expect(csv, contains('Expenses,40.00'));
    expect(csv, contains('Net result,350.00'));
    expect(csv, contains('Expenses and extra income entries'));
    expect(csv, contains('Sara Bekele'));
  });

  test('dashboard snapshot includes money totals and entries', () {
    final snapshot = DashboardSnapshot.fromMap({
      'business_date': '2026-12-29',
      'sales_count': 1,
      'total': 300,
      'cash_total': 200,
      'income_total': 90,
      'expense_total': 40,
      'net_result': 350,
      'cash_income': 50,
      'cash_expense': 15,
      'expected_cash': 235,
      'per_cashier': const [],
      'trend': const [],
      'recent_receipts': const [],
      'money_entries': [_entryMap(type: 'income')],
    });
    expect(snapshot.incomeTotal, 90);
    expect(snapshot.expenseTotal, 40);
    expect(snapshot.netResult, 350);
    expect(snapshot.expectedCash, 235);
    expect(snapshot.moneyEntries.single.entryType, MoneyEntryType.income);
  });
}
