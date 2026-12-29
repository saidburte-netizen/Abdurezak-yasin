import 'package:alfiya/features/reports/data/report_export.dart';
import 'package:alfiya/features/reports/data/report_pdf_builder.dart';
import 'package:alfiya/features/reports/domain/admin_report.dart';
import 'package:alfiya/features/reports/domain/dashboard_snapshot.dart';
import 'package:alfiya/features/reports/domain/day_report.dart';
import 'package:alfiya/features/settings/domain/shop_settings.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _dayMap() => {
  'shop_id': 'shop-1',
  'shop_name': 'Main shop',
  'business_date': '2026-12-29',
  'cashier_id': 'cashier-1',
  'cashier_name': 'Sara Bekele',
  'sales_count': 4,
  'voided_count': 0,
  'voided_total': 0,
  'subtotal': 180,
  'discount': 5,
  'tax': 2,
  'total': 177,
  'cash_total': 120,
  'bank_total': 30,
  'telebirr_total': 27,
  'transfer_total': 57,
  'items_sold': 9,
  'items': [
    {
      'product_id': 'pt-20',
      'name': 'Bread 20 ETB',
      'category_name': 'Bread',
      'unit': 'piece',
      'price': 20,
      'sold': 5,
      'sold_amount': 100,
      'received': 40,
      'remaining': 35,
    },
  ],
  'counted_cash': 100,
  'difference': -20,
  'closed_at': '2026-12-29T15:00:00Z',
  'note': 'evening count',
};

Map<String, dynamic> _adminMap() => {
  'from': '2026-12-01',
  'to': '2026-12-29',
  'summary': {
    'sales_count': 6,
    'subtotal': 400,
    'discount': 5,
    'tax': 2,
    'total': 397,
    'cash_total': 250,
    'bank_total': 100,
    'telebirr_total': 47,
    'transfer_total': 147,
    'items_sold': 20,
    'voided_count': 1,
    'voided_total': 15,
  },
  'by_cashier': [
    {
      'id': 'cashier-1',
      'name': 'Sara Bekele',
      'sales_count': 4,
      'total': 300,
      'cash_total': 200,
      'bank_total': 100,
      'telebirr_total': 0,
      'transfer_total': 100,
      'items_sold': 15,
    },
    {
      'id': 'cashier-2',
      'name': 'Hanna, "H"',
      'sales_count': 2,
      'total': 97,
      'cash_total': 50,
      'bank_total': 0,
      'telebirr_total': 47,
      'transfer_total': 47,
      'items_sold': 5,
    },
  ],
  'by_shop': [
    {
      'id': 'shop-1',
      'name': 'Main shop',
      'sales_count': 5,
      'total': 350,
      'cash_total': 220,
      'bank_total': 100,
      'telebirr_total': 30,
      'transfer_total': 130,
      'items_sold': 18,
    },
  ],
  'by_day': [
    {
      'date': '2026-12-28',
      'sales_count': 2,
      'total': 150,
      'cash_total': 100,
      'bank_total': 50,
      'telebirr_total': 0,
      'transfer_total': 50,
    },
    {
      'date': '2026-12-29',
      'sales_count': 4,
      'total': 247,
      'cash_total': 150,
      'bank_total': 50,
      'telebirr_total': 47,
      'transfer_total': 97,
    },
  ],
  'by_price_tag': [
    {
      'name': 'Bread 20 ETB',
      'category_name': 'Bread',
      'unit': 'piece',
      'quantity': 12,
      'amount': 240,
    },
  ],
};

void main() {
  test('day report parses json and csv', () {
    final report = DayReport.fromMap(_dayMap());
    expect(report.shopName, 'Main shop');
    expect(report.salesCount, 4);
    expect(report.cashTotal, 120);
    expect(report.transferTotal, 57);
    expect(report.expectedCash, 120);
    expect(report.countedCash, 100);
    expect(report.difference, -20);
    expect(report.isClosed, isTrue);
    expect(report.items.single.name, 'Bread 20 ETB');
    expect(report.items.single.sold, 5);
    expect(report.items.single.remaining, 35);

    final csv = ReportExport.dayReportCsv(report);
    expect(csv, contains('Alfiya day report'));
    expect(csv, contains('Cash,120.00'));
    expect(csv, contains('Bank,30.00'));
    expect(csv, contains('Telebirr,27.00'));
    expect(csv, contains('Counted cash,100.00'));
    expect(csv, contains('Difference,-20.00'));
    expect(csv, contains('Bread 20 ETB,Bread,40,5,35,100.00'));
  });

  test('admin report parses json and csv escapes names', () {
    final report = AdminReport.fromMap(_adminMap());
    expect(report.summary.total, 397);
    expect(report.summary.voidedCount, 1);
    expect(report.byCashier.length, 2);
    expect(report.byShop.single.name, 'Main shop');
    expect(report.byDay.length, 2);
    expect(report.byDay.first.date, DateTime(2026, 12, 28));
    expect(report.byPriceTag.single.quantity, 12);

    final csv = ReportExport.adminReportCsv(report);
    expect(csv, contains('Overall'));
    expect(csv, contains('Receipts,6'));
    expect(csv, contains('Cash,250.00'));
    expect(csv, contains('Transfer total,147.00'));
    expect(csv, contains('Per day'));
    expect(csv, contains('2026-12-28,2,0,100.00,50.00,0.00,150.00'));
    expect(csv, contains('Per shop'));
    expect(csv, contains('Per cashier'));
    expect(csv, contains('"Hanna, ""H"""'));
    expect(csv, contains('Per price tag'));
    expect(csv, contains('Bread 20 ETB,Bread,12,240.00'));
    expect(ReportExport.adminReportCsvBytes(report), isNotEmpty);
  });

  test('dashboard snapshot parses groups, low stock and receipts', () {
    final snapshot = DashboardSnapshot.fromMap({
      'business_date': '2026-12-29',
      'sales_count': 4,
      'total': 247,
      'cash_total': 150,
      'bank_total': 50,
      'telebirr_total': 47,
      'transfer_total': 97,
      'items_sold': 9,
      'month_total': 1200,
      'stock_remaining': 88,
      'low_stock_count': 1,
      'low_stock_items': [
        {
          'name': 'Cake 120 ETB',
          'shop_name': 'Main shop',
          'remaining': 2,
          'unit': 'piece',
          'low_stock_level': 3,
        },
      ],
      'per_cashier': [
        {
          'id': 'cashier-1',
          'name': 'Sara Bekele',
          'sales_count': 4,
          'total': 247,
          'cash_total': 150,
          'bank_total': 50,
          'telebirr_total': 47,
          'transfer_total': 97,
        },
      ],
      'trend': [
        {'date': '2026-12-28', 'sales_count': 0, 'total': 0},
        {'date': '2026-12-29', 'sales_count': 4, 'total': 247},
      ],
      'recent_receipts': [
        {
          'id': 'sale-1',
          'receipt_number': 'R-261229-AAAA-0004',
          'total': 60,
          'payment_method': 'telebirr',
          'status': 'completed',
          'created_at': '2026-12-29T10:00:00Z',
          'cashier_name': 'Sara Bekele',
          'shop_name': 'Main shop',
          'items_count': 2,
        },
      ],
    });
    expect(snapshot.today.total, 247);
    expect(snapshot.stockRemaining, 88);
    expect(snapshot.lowStockCount, 1);
    expect(snapshot.lowStockItems.single.name, 'Cake 120 ETB');
    expect(snapshot.perCashier.single.name, 'Sara Bekele');
    expect(snapshot.trend.length, 2);
    expect(snapshot.recentReceipts.single.paymentLabel, 'Telebirr');
    expect(snapshot.recentReceipts.single.itemsCount, 2);
  });

  testWidgets('pdf builders produce a valid PDF', (tester) async {
    final day = DayReport.fromMap(_dayMap());
    final admin = AdminReport.fromMap(_adminMap());
    final dayPdf = await ReportPdfBuilder.dayReport(day);
    final adminPdf = await ReportPdfBuilder.adminReport(admin);
    expect(String.fromCharCodes(dayPdf.take(4)), '%PDF');
    expect(String.fromCharCodes(adminPdf.take(4)), '%PDF');
    expect(dayPdf.length, greaterThan(1000));
    expect(adminPdf.length, greaterThan(1000));
  });

  test('shop settings maps tax rate and defaults', () {
    final settings = ShopSettings.fromMap({
      'brand_name': 'Alfiya Bread and Cake House',
      'logo_url': null,
      'address': 'Merkato, Addis Ababa',
      'phone': '+251 911 000 000',
      'tin': '0012345678',
      'receipt_footer': 'Thank you!',
      'currency': 'ETB',
      'tax_enabled': true,
      'tax_rate': 15,
    });
    expect(settings.brandName, 'Alfiya Bread and Cake House');
    expect(settings.taxEnabled, isTrue);
    expect(settings.taxRateBp, 1500);
    expect(settings.tin, '0012345678');
  });
}
