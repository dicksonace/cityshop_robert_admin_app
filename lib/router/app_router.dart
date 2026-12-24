import 'package:go_router/go_router.dart';

import '../screens/auth_screens.dart';
import '../screens/china_screens.dart';
import '../screens/extra_screens.dart';
import '../screens/frpgh_screens.dart';
import '../screens/rmb_wallet_screens.dart';
import '../screens/gsm_tools_screens.dart';
import '../screens/home_screen.dart';
import '../screens/korapay_screens.dart';
import '../screens/kyc_screens.dart';
import '../screens/money_screens.dart';
import '../screens/more_screens.dart';
import '../screens/orders_screens.dart';
import '../screens/sellers_screens.dart';
import '../screens/settings_screens.dart';
import '../screens/shell_screen.dart';
import '../store/admin_store.dart';

GoRouter createRouter(AdminStore store) {
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: store,
    redirect: (context, state) {
      final loc = state.matchedLocation;
      if (store.booting) {
        return loc == '/splash' ? null : '/splash';
      }
      if (loc == '/splash') {
        return store.isLoggedIn ? '/home' : '/login';
      }
      final public = loc == '/login';
      if (!store.isLoggedIn && !public) return '/login';
      if (store.isLoggedIn && public) return '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      ShellRoute(
        builder: (context, state, child) => AdminShellScreen(child: child),
        routes: [
          GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
          GoRoute(path: '/sellers', builder: (_, _) => const SellersScreen()),
          GoRoute(
            path: '/orders',
            builder: (_, state) => OrdersScreen(
              initialTab: state.uri.queryParameters['tab'] ?? 'all',
            ),
          ),
          GoRoute(
            path: '/money',
            builder: (_, state) => MoneyScreen(
              initialTab: state.uri.queryParameters['tab'] ?? 'withdrawals',
            ),
          ),
          GoRoute(path: '/more', builder: (_, _) => const MoreScreen()),
        ],
      ),
      GoRoute(
        path: '/sellers/:id',
        builder: (_, state) => SellerDetailScreen(
          id: int.parse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/orders/:id',
        builder: (_, state) => OrderDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/products', builder: (_, _) => const ProductsScreen()),
      GoRoute(path: '/disputes', builder: (_, _) => const DisputesScreen()),
      GoRoute(path: '/pending-funds', builder: (_, _) => const PendingFundsScreen()),
      GoRoute(path: '/wallet-funding', builder: (_, _) => const WalletFundingScreen()),
      GoRoute(path: '/buyers', builder: (_, _) => const BuyersScreen()),
      GoRoute(
        path: '/buyers/:id',
        builder: (_, state) => BuyerDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/kyc', builder: (_, _) => const KycQueueScreen()),
      GoRoute(
        path: '/kyc/:id',
        builder: (_, state) => KycDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/invites', builder: (_, _) => const InvitesScreen()),
      GoRoute(path: '/reports', builder: (_, _) => const ReportsScreen()),
      GoRoute(path: '/categories', builder: (_, _) => const CategoriesScreen()),
      GoRoute(path: '/stores', builder: (_, _) => const StoresScreen()),
      GoRoute(
        path: '/stores/:id',
        builder: (_, state) => StoreDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/chats', builder: (_, _) => const ChatsScreen()),
      GoRoute(
        path: '/chats/:id',
        builder: (_, state) => ChatDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/contact', builder: (_, _) => const ContactScreen()),
      GoRoute(path: '/announcements', builder: (_, _) => const AnnouncementsScreen(audience: 'sellers')),
      GoRoute(path: '/buyer-announcements', builder: (_, _) => const AnnouncementsScreen(audience: 'buyers')),
      GoRoute(path: '/transactions', builder: (_, _) => const TransactionsScreen()),
      GoRoute(path: '/korapay-payments', builder: (_, _) => const KorapayPaymentsScreen()),
      GoRoute(path: '/china-transfers', builder: (_, _) => const ChinaTransfersScreen()),
      GoRoute(
        path: '/china-transfers/:id',
        builder: (_, state) => ChinaTransferDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/rmb-wallet', builder: (_, _) => const RmbHomeScreen()),
      GoRoute(path: '/rmb-wallet/users', builder: (_, state) => RmbUsersScreen(status: state.uri.queryParameters['status'])),
      GoRoute(path: '/rmb-wallet/deposits', builder: (_, state) => RmbDepositsScreen(status: state.uri.queryParameters['status'])),
      GoRoute(path: '/rmb-wallet/transfers', builder: (_, state) => RmbTransfersScreen(status: state.uri.queryParameters['status'])),
      GoRoute(path: '/rmb-wallet/withdrawals', builder: (_, state) => RmbWithdrawalsScreen(status: state.uri.queryParameters['status'])),
      GoRoute(path: '/rmb-wallet/rmb-sells', builder: (_, state) => RmbSellsScreen(status: state.uri.queryParameters['status'])),
      GoRoute(path: '/rmb-wallet/transactions', builder: (_, _) => const RmbTransactionsScreen()),
      GoRoute(path: '/rmb-wallet/usdt-withdrawals', builder: (_, state) => RmbUsdtWithdrawalsScreen(status: state.uri.queryParameters['status'])),
      GoRoute(path: '/rmb-wallet/settings', builder: (_, _) => const RmbSettingsScreen()),
      GoRoute(path: '/rmb-wallet/add-funds', builder: (_, _) => const RmbAddFundsScreen()),
      GoRoute(
        path: '/rmb-wallet/:resource/:id',
        builder: (_, state) => RmbRecordScreen(resource: state.pathParameters['resource']!, id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/frpgh', builder: (_, _) => const FrpghHomeScreen()),
      GoRoute(
        path: '/frpgh/orders',
        builder: (_, state) => FrpghOrdersScreen(status: state.uri.queryParameters['status']),
      ),
      GoRoute(
        path: '/frpgh/orders/:id',
        builder: (_, state) => FrpghOrderDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/frpgh/funding', builder: (_, _) => const FrpghFundingScreen()),
      GoRoute(path: '/frpgh/users', builder: (_, _) => const FrpghUsersScreen()),
      GoRoute(path: '/frpgh/legacy', builder: (_, _) => const FrpghLegacyScreen()),
      GoRoute(
        path: '/frpgh/users/:id',
        builder: (_, state) => FrpghUserDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/frpgh/payments', builder: (_, _) => const FrpghPaymentsScreen()),
      GoRoute(path: '/frpgh/catalog', builder: (_, _) => const FrpghCatalogScreen()),
      GoRoute(path: '/frpgh/settings', builder: (_, _) => const FrpghSettingsScreen()),
      GoRoute(path: '/gsm-tools', redirect: (_, _) => '/gsm-tools/orders'),
      GoRoute(path: '/gsm-tools/orders', builder: (_, _) => const GsmToolsScreen()),
      GoRoute(
        path: '/gsm-tools/services/:type',
        builder: (_, state) => GsmServiceGroupScreen(type: state.pathParameters['type'] ?? 'imei'),
      ),
      GoRoute(
        path: '/gsm-tools/:id',
        builder: (_, state) => GsmToolDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/sell-rmb', builder: (_, _) => const SellRmbScreen()),
      GoRoute(
        path: '/sell-rmb/:id',
        builder: (_, state) => SellRmbDetailScreen(id: int.parse(state.pathParameters['id']!)),
      ),
      GoRoute(path: '/china-settings', builder: (_, _) => const ChinaSettingsScreen()),
      GoRoute(path: '/sell-rmb-settings', builder: (_, _) => const SellRmbSettingsScreen()),
      GoRoute(path: '/settings/security', builder: (_, _) => const SecurityScreen()),
      GoRoute(path: '/settings/sms', builder: (_, _) => const SmsSettingsScreen()),
      GoRoute(path: '/settings/paystack', builder: (_, _) => const PaystackSettingsScreen()),
      GoRoute(path: '/settings/withdrawal', builder: (_, _) => const WithdrawalSettingsScreen()),
      GoRoute(path: '/settings/manual-funding', builder: (_, _) => const ManualFundingSettingsScreen()),
    ],
  );
}
