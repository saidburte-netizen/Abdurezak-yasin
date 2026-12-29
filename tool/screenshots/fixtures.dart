import 'package:alfiya/features/auth/domain/app_profile.dart';
import 'package:alfiya/features/categories/domain/category.dart';
import 'package:alfiya/features/products/domain/product.dart';
import 'package:alfiya/features/sales/data/sale_catalog_repository.dart';
import 'package:alfiya/features/sales/domain/sale.dart';
import 'package:alfiya/features/settings/domain/shop_settings.dart';
import 'package:alfiya/features/shops/domain/shop.dart';
import 'package:alfiya/features/stock/domain/stock.dart';

const shopMain = Shop(
  id: 'shop-1',
  name: 'Main shop',
  address: 'Bole Road, Addis Ababa',
  phone: '+251 911 234 567',
  isActive: true,
);
const shopBranch = Shop(
  id: 'shop-2',
  name: 'Piassa branch',
  address: 'Piassa, Addis Ababa',
  phone: '+251 911 765 432',
  isActive: true,
);
const shopsFixture = [shopMain, shopBranch];

const adminProfile = AppProfile(
  id: 'admin-1',
  email: 'admin@alfiya.et',
  fullName: 'Alfiya Admin',
  role: UserRole.admin,
  shopId: null,
  shopName: null,
  canDiscount: true,
  canReprint: true,
  canFillStock: true,
  isActive: true,
);

const cashierProfile = AppProfile(
  id: 'cashier-1',
  email: 'sara@alfiya.et',
  fullName: 'Sara Bekele',
  role: UserRole.cashier,
  shopId: 'shop-1',
  shopName: 'Main shop',
  canDiscount: true,
  canReprint: true,
  canFillStock: true,
  isActive: true,
);

const cashiersFixture = [cashierProfile];

const breadCategory = Category(
  id: 'cat-bread',
  name: 'Bread',
  sortOrder: 1,
  isActive: true,
);
const cakeCategory = Category(
  id: 'cat-cake',
  name: 'Cake',
  sortOrder: 2,
  isActive: true,
);
const categoriesFixture = [breadCategory, cakeCategory];

const priceTagsFixture = [
  Product(
    id: 'pt-bread-20',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    name: 'Bread 20 ETB',
    price: 20,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 5,
    isActive: true,
  ),
  Product(
    id: 'pt-bread-50',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    name: 'Bread 50 ETB',
    price: 50,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 5,
    isActive: true,
  ),
  Product(
    id: 'pt-bread-35',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    name: 'Bread 35 ETB',
    price: 35,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 5,
    isActive: true,
  ),
  Product(
    id: 'pt-cake-120',
    categoryId: 'cat-cake',
    categoryName: 'Cake',
    name: 'Cake 120 ETB',
    price: 120,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 2,
    isActive: true,
  ),
  Product(
    id: 'pt-cake-250',
    categoryId: 'cat-cake',
    categoryName: 'Cake',
    name: 'Cake 250 ETB',
    price: 250,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 2,
    isActive: true,
  ),
];

const stockFixture = [
  StockLine(
    productId: 'pt-bread-20',
    name: 'Bread 20 ETB',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    unit: 'piece',
    price: 20,
    imageUrl: null,
    lowStockLevel: 5,
    remaining: 42,
  ),
  StockLine(
    productId: 'pt-bread-50',
    name: 'Bread 50 ETB',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    unit: 'piece',
    price: 50,
    imageUrl: null,
    lowStockLevel: 5,
    remaining: 18,
  ),
  StockLine(
    productId: 'pt-bread-35',
    name: 'Bread 35 ETB',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    unit: 'piece',
    price: 35,
    imageUrl: null,
    lowStockLevel: 5,
    remaining: 4,
  ),
  StockLine(
    productId: 'pt-cake-120',
    name: 'Cake 120 ETB',
    categoryId: 'cat-cake',
    categoryName: 'Cake',
    unit: 'piece',
    price: 120,
    imageUrl: null,
    lowStockLevel: 2,
    remaining: 9,
  ),
  StockLine(
    productId: 'pt-cake-250',
    name: 'Cake 250 ETB',
    categoryId: 'cat-cake',
    categoryName: 'Cake',
    unit: 'piece',
    price: 250,
    imageUrl: null,
    lowStockLevel: 2,
    remaining: 0,
  ),
];

const dayStockFixture = [
  DayStockRow(
    productId: 'pt-bread-20',
    productName: 'Bread 20 ETB',
    categoryName: 'Bread',
    unit: 'piece',
    price: 20,
    carriedOver: 10,
    delivered: 60,
    sold: 28,
    voided: 0,
    returned: 0,
    damaged: 0,
    adjusted: 0,
    remaining: 42,
    filledBy: 'Sara Bekele',
  ),
  DayStockRow(
    productId: 'pt-bread-50',
    productName: 'Bread 50 ETB',
    categoryName: 'Bread',
    unit: 'piece',
    price: 50,
    carriedOver: 6,
    delivered: 30,
    sold: 18,
    voided: 0,
    returned: 0,
    damaged: 0,
    adjusted: 0,
    remaining: 18,
    filledBy: 'Sara Bekele',
  ),
  DayStockRow(
    productId: 'pt-cake-120',
    productName: 'Cake 120 ETB',
    categoryName: 'Cake',
    unit: 'piece',
    price: 120,
    carriedOver: 4,
    delivered: 12,
    sold: 7,
    voided: 0,
    returned: 0,
    damaged: 0,
    adjusted: 0,
    remaining: 9,
    filledBy: 'Alfiya Admin',
  ),
];

const settingsFixture = ShopSettings(
  brandName: 'Alfiya',
  logoUrl: null,
  address: 'Bole Road, Addis Ababa',
  phone: '+251 911 234 567',
  tin: '0012345678',
  receiptFooter: 'Thank you for shopping with us!',
  currency: 'ETB',
  taxEnabled: false,
  taxRate: 0,
);

final catalogFixture = SaleCatalog(
  shopId: 'shop-1',
  shop: shopMain,
  products: priceTagsFixture,
  categories: categoriesFixture,
  stock: const {
    'pt-bread-20': 42,
    'pt-bread-50': 18,
    'pt-bread-35': 4,
    'pt-cake-120': 9,
    'pt-cake-250': 0,
  },
  settings: settingsFixture,
  fromCache: false,
);

SaleWithItems saleFixture({
  String id = 'sale-1',
  String receipt = 'R-261229-5H0P-0007',
  PaymentMethod method = PaymentMethod.cash,
  num total = 290,
  String? cashierName = 'Sara Bekele',
  String? shopName = 'Main shop',
  DateTime? createdAt,
}) {
  final at = createdAt ?? DateTime.utc(2026, 12, 29, 7, 15);
  return SaleWithItems(
    sale: Sale(
      id: id,
      receiptNumber: receipt,
      shopId: 'shop-1',
      cashierId: 'cashier-1',
      isVoided: false,
      subtotal: total,
      discountAmount: 0,
      taxAmount: 0,
      total: total,
      paymentMethod: method,
      paymentReference: method == PaymentMethod.cash ? null : 'TR-88213',
      cashReceived: method == PaymentMethod.cash ? total + 10 : 0,
      changeAmount: method == PaymentMethod.cash ? 10 : 0,
      businessDate: DateTime(2026, 12, 29),
      createdAt: at,
      voidedAt: null,
      voidReason: null,
      cashierName: cashierName,
      shopName: shopName,
    ),
    items: const [
      SaleItem(
        productId: 'pt-bread-20',
        productName: 'Bread 20 ETB',
        categoryName: 'Bread',
        unit: 'piece',
        quantity: 7,
        unitPrice: 20,
        lineTotal: 140,
      ),
      SaleItem(
        productId: 'pt-bread-50',
        productName: 'Bread 50 ETB',
        categoryName: 'Bread',
        unit: 'piece',
        quantity: 3,
        unitPrice: 50,
        lineTotal: 150,
      ),
    ],
  );
}
