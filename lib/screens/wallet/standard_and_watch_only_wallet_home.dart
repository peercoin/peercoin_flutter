import 'dart:io';

import 'package:app_bar_with_search_switch/app_bar_with_search_switch.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:peercoin/data_sources/electrum_backend.dart';
import 'package:peercoin/providers/server_provider.dart';
import 'package:peercoin/screens/wallet/wallet_sign_transaction.dart';
import 'package:peercoin/widgets/wallet/tabs/address_tab/addresses_tab_watch_only.dart';
import 'package:peercoin/widgets/wallet/wallet_home/wallet_delete_watch_only_bottom_sheet.dart';
import 'package:peercoin/widgets/wallet/wallet_home/wallet_hide_bottom_sheet.dart';
import 'package:peercoin/widgets/wallet/wallet_home/wallet_reset_bottom_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/available_coins.dart';
import '../../models/hive/coin_wallet.dart';
import '../../models/hive/wallet_transaction.dart';
import '../../providers/wallet_provider.dart';
import '../../providers/app_settings_provider.dart';
import '../../providers/connection_provider.dart';
import '../../tools/app_localizations.dart';
import '../../tools/app_routes.dart';
import '../../tools/auth.dart';
import '../../tools/logger_wrapper.dart';
import '../../tools/price_ticker.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/wallet/tabs/address_tab/addresses_tab.dart';
import '../../widgets/wallet/tabs/receive_tab.dart';
import '../../widgets/wallet/tabs/send_tab.dart';
import '../../widgets/wallet/tabs/transactions_list.dart';
import '../../widgets/wallet/wallet_home/wallet_rescan_bottom_sheet.dart';

class StandardAndWatchOnlyWalletHomeScreen extends StatefulWidget {
  const StandardAndWatchOnlyWalletHomeScreen({super.key});

  @override
  State<StandardAndWatchOnlyWalletHomeScreen> createState() =>
      _WalletHomeState();
}

class _WalletHomeState extends State<StandardAndWatchOnlyWalletHomeScreen>
    with WidgetsBindingObserver {
  bool _initial = true;
  String _unusedAddress = '';
  WalletTab _selectedTab = WalletTab.transactions;
  int _latestBlock = 0;
  late CoinWallet _wallet;
  late BackendConnectionState _connectionState = BackendConnectionState.waiting;
  late ConnectionProvider _connectionProvider;
  late WalletProvider _walletProvider;
  late AppSettingsProvider _appSettings;
  late Iterable _listenedAddresses;
  late List<WalletTransaction> _walletTransactions = [];
  late ServerProvider _servers;
  String? _address;
  String? _label;
  String _searchString = '';

  void changeTab(WalletTab t, [String? addr, String? lab]) {
    setState(() {
      _selectedTab = t;
      if (_selectedTab == WalletTab.send) {
        //Passes address from addresses_tab to send_tab (send to)
        _address = addr;
        _label = lab;
      }
    });
  }

  void checkPendingNotifications() async {
    if (_wallet.pendingTransactionNotifications.isNotEmpty) {
      await Future.delayed(
        const Duration(seconds: 2),
        () {
          if (_connectionProvider.openReplies.isEmpty) {
            _wallet.clearPendingTransactionNotifications();
          } else {
            checkPendingNotifications();
          }
        },
      );
    }
  }

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    super.initState();
  }

  @override
  void dispose() {
    _walletProvider.closeWallet(_wallet.name);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.resumed) {
      await _connectionProvider.init(
        _wallet.name,
        requestedFromWalletHome: true,
        fromConnectivityChangeOrLifeCycle: true,
      );
      if (_appSettings.selectedCurrency.isNotEmpty) {
        PriceTicker.checkUpdate(_appSettings);
      }
      checkPendingNotifications();
    }
  }

  void _triggerRescanBottomSheet() async {
    // show bottom sheet
    showModalBottomSheet(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20.0),
      ),
      isDismissible: false,
      enableDrag: false,
      builder: (BuildContext context) {
        return const WalletRescanBottomSheet();
      },
      context: context,
    );

    // check if _connectionProvider.openReplies has been empty for longer than 5 seconds
    await _checkOpenRepliesEmptyLongerThanFiveSeconds();

    // scan done
    LoggerWrapper.logInfo(
      'WalletHome',
      '_triggerRescanBottomSheet',
      'scan done, removing bottom sheet',
    );

    // remove flag
    await _walletProvider.updateDueForRescan(
      identifier: _wallet.name,
      newState: false,
    );

    // pop bottom sheet
    if (mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _checkOpenRepliesEmptyLongerThanFiveSeconds() async {
    bool isEmptyForFiveSeconds = false;
    Duration emptyDuration = const Duration(seconds: 0);

    while (!isEmptyForFiveSeconds) {
      if (_connectionProvider.openReplies.isEmpty) {
        await Future.delayed(const Duration(seconds: 1)); // Wait for 1 second
        emptyDuration += const Duration(seconds: 1);

        if (emptyDuration >= const Duration(seconds: 5)) {
          isEmptyForFiveSeconds = true;
        }
      } else {
        emptyDuration = const Duration(seconds: 0); // Reset the duration
        await Future.delayed(const Duration(seconds: 1)); // Wait for 1 second
      }
    }
  }

  Future<void> _performInit() async {
    final arguments = ModalRoute.of(context)!.settings.arguments as Map;
    _wallet = arguments['wallet'];

    _connectionProvider = Provider.of<ConnectionProvider>(context);
    _walletProvider = Provider.of<WalletProvider>(context);
    _appSettings = context.read<AppSettingsProvider>();
    _servers = Provider.of<ServerProvider>(context);

    _connectionProvider.setDataSource(
      ElectrumBackend(
        _walletProvider,
        _servers,
      ),
    );

    await _walletProvider.generateUnusedAddress(_wallet.name);
    _walletTransactions =
        await _walletProvider.getWalletTransactions(_wallet.name);
    await _connectionProvider.init(
      _wallet.name,
      requestedFromWalletHome: true,
    );

    if (_appSettings.authenticationOptions!['walletHome']!) {
      if (mounted) {
        await Auth.requireAuth(
          context: context,
          biometricsAllowed: _appSettings.biometricsAllowed,
          canCancel: false,
        );
      }
    }

    if (!kIsWeb) {
      if (Platform.isIOS || Platform.isAndroid) {
        if (_wallet.letterCode != 'tPPC') {
          _triggerHighValueAlert();
        }
      }
    }

    checkPendingNotifications();
    if (mounted) {
      context.loaderOverlay.hide();
    }

    if (arguments.containsKey('pushedAddress')) {
      changeTab(WalletTab.send, arguments['pushedAddress']);
    }

    //check if wallet is due for rescan
    if (_wallet.dueForRescan == true) {
      _triggerRescanBottomSheet();
    }
  }

  @override
  void didChangeDependencies() async {
    if (_initial == true) {
      setState(() {
        _initial = false;
      });

      await _performInit();
    } else {
      _connectionState = _connectionProvider.connectionState;
      _unusedAddress = _walletProvider.getUnusedAddress(_wallet.name);

      _listenedAddresses = _connectionProvider.listenedAddresses.keys;
      if (_connectionState == BackendConnectionState.connected) {
        if (_listenedAddresses.isEmpty) {
          //listenedAddresses not populated after reconnect - resubscribe or initial subscribe

          if (_wallet.dueForRescan == true) {
            //watch all addresses with status null as well
            _connectionProvider.subscribeToScriptHashes(
              await _walletProvider.getAllWalletScriptHashes(_wallet.name),
            );
          } else {
            //only subscribe to watched addresses
            _connectionProvider.subscribeToScriptHashes(
              await _walletProvider.getWatchedWalletScriptHashes(_wallet.name),
            );
          }
          //try to rebroadcast pending tx
          _rebroadCastUnsendTx();
        } else if (_listenedAddresses.contains(_unusedAddress) == false &&
            _wallet.watchOnly == false) {
          //subscribe to newly created addresses
          LoggerWrapper.logInfo(
            'WalletHome',
            'didChangeDependencies',
            'subscribing to $_unusedAddress (unusedAddress))',
          );

          _connectionProvider.subscribeToScriptHashes(
            await _walletProvider.getWatchedWalletScriptHashes(
              _wallet.name,
              _unusedAddress,
            ),
          );
        }
      }
      if (_connectionProvider.latestBlock > _latestBlock) {
        //new block
        LoggerWrapper.logInfo(
          'WalletHome',
          'didChangeDependencies',
          'new block ${_connectionProvider.latestBlock}',
        );
        _latestBlock = _connectionProvider.latestBlock;

        final maturity = AvailableCoins.getSpecificCoin(
          _wallet.name,
        ).coinbaseMaturity;
        var unconfirmedTx = _walletTransactions.where(
          (element) =>
              (element.confirmations < 6 &&
                  element.confirmations != -1 &&
                  element.timestamp != -1) ||
              // immature coinbase/coinstake, or stored before that flag existed
              _wallet.utxos.any((utxo) => utxo.hash == element.txid) &&
                  (element.isCoinbaseOrCoinstake == null ||
                      element.isCoinbaseOrCoinstake == true &&
                          element.confirmations < maturity),
        );
        for (var element in unconfirmedTx) {
          LoggerWrapper.logInfo(
            'WalletHome',
            'didChangeDependencies',
            'requesting update for ${element.txid}',
          );
          _connectionProvider.requestTxUpdate(element.txid);
        }

        //unconfirmed balance? update balance
        if (_wallet.unconfirmedBalance > 0) {
          await _walletProvider.updateWalletBalance(_wallet.name);
        }
      }
    }

    super.didChangeDependencies();
  }

  void _rebroadCastUnsendTx() {
    var nonBroadcastedTx = _walletTransactions.where(
      (element) =>
          element.broadCasted == false &&
          element.confirmations == 0 &&
          element.direction == 'out',
    );
    for (var element in nonBroadcastedTx) {
      _connectionProvider.broadcastTransaction(
        element.broadcastHex,
        element.txid,
      );
    }
  }

  void _triggerHighValueAlert() async {
    if (_appSettings.selectedCurrency.isNotEmpty) {
      //price feed enabled
      var prefs = await SharedPreferences.getInstance();
      var discarded = prefs.getBool('highValueNotice') ?? false;
      if (!discarded &&
          PriceTicker.renderPrice(
                _wallet.balance /
                    AvailableCoins.getDecimalProduct(
                      identifier: _wallet.name,
                    ),
                'USD',
                _wallet.letterCode,
                _appSettings.exchangeRates,
              ) >=
              1000) {
        //Coins worth 1000 USD or more
        if (mounted) {
          await showDialog(
            context: context,
            builder: (_) => AlertDialog(
              title: Text(
                AppLocalizations.instance.translate('wallet_value_alert_title'),
              ),
              content: Text(
                AppLocalizations.instance
                    .translate('wallet_value_alert_content'),
              ),
              actions: <Widget>[
                TextButton.icon(
                  label: Text(AppLocalizations.instance.translate('not_again')),
                  icon: const Icon(Icons.cancel),
                  onPressed: () async {
                    final navigator = Navigator.of(context);
                    await prefs.setBool('highValueNotice', true);
                    navigator.pop();
                  },
                ),
                TextButton.icon(
                  label: Text(
                    AppLocalizations.instance.translate('jail_dialog_button'),
                  ),
                  icon: const Icon(Icons.check),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          );
        }
      }
    }
  }

  @override
  void deactivate() async {
    if (ModalRoute.of(context)!.settings.arguments != null) {
      await _connectionProvider.closeConnection();
    }
    super.deactivate();
  }

  void _selectPopUpMenuItem(String value) {
    switch (value) {
      case 'import_wallet':
        Navigator.of(context).pushNamed(
          Routes.importPaperWallet,
          arguments: _wallet.name,
        );
        break;
      case 'import_wif':
        Navigator.of(context).pushNamed(
          Routes.importWif,
          arguments: _wallet.name,
        );
        break;
      case 'message_signing':
        Navigator.of(context).pushNamed(
          Routes.walletMessageSigning,
          arguments: _wallet.name,
        );
        break;
      case 'verification':
        Navigator.of(context).pushNamed(
          Routes.walletMessageVerification,
          arguments: _wallet.name,
        );
        break;
      case 'change_title':
        titleEditDialog(context, _wallet);
        break;
      case 'reset_wallet':
        _triggerResetBottomSheet();
        break;
      case 'transaction_signing':
        Navigator.of(context).pushNamed(
          Routes.walletTransactionSigning,
          arguments: WalletSignTransactionArguments(
            walletName: _wallet.name,
            coinLetterCode: _wallet.letterCode,
          ),
        );
        break;
      case 'hide_wallet':
        _triggerHideBottomSheet();
        break;
      case 'delete_watchonly_wallet':
        _triggerDeleteWatchOnlyBottomSheet();
        break;
      default:
    }
  }

  void _triggerDeleteWatchOnlyBottomSheet() async {
    await showModalBottomSheet(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20.0),
      ),
      isDismissible: false,
      enableDrag: false,
      builder: (BuildContext context) {
        return WalletDeleteWatchOnlyBottomSheet(
          action: () async {
            await _walletProvider.deleteWatchOnlyWallet(_wallet.name);
            if (context.mounted) {
              Navigator.of(context).popUntil((route) => route.isFirst);
            }
          },
        );
      },
      context: context,
    );
  }

  void _triggerHideBottomSheet() async {
    await showModalBottomSheet(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20.0),
      ),
      isDismissible: false,
      enableDrag: false,
      builder: (BuildContext context) {
        return WalletHideBottomSheet(
          hidden: _wallet.hidden,
          action: () async {
            await _walletProvider.setHideWallet(_wallet.name, !_wallet.hidden);

            if (context.mounted) {
              Navigator.of(context).pop(); // pops modal bottom sheet
            }
          },
        );
      },
      context: context,
    );
  }

  void _triggerResetBottomSheet() async {
    await showModalBottomSheet(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20.0),
      ),
      isDismissible: false,
      enableDrag: false,
      builder: (BuildContext context) {
        return WalletResetBottomSheet(
          action: () async {
            context.loaderOverlay.show();

            await _walletProvider.prepareForRescan(
              _wallet.name,
            );
            final allAddr =
                await _walletProvider.getAllWalletScriptHashes(_wallet.name);
            _connectionProvider.subscribeToScriptHashes(allAddr);

            await _checkOpenRepliesEmptyLongerThanFiveSeconds();

            await _walletProvider.updateDueForRescan(
              identifier: _wallet.name,
              newState: false,
            );

            if (context.mounted) {
              context.loaderOverlay.hide();
              Navigator.of(context).pop(); // pops modal bottom sheet
            }
          },
        );
      },
      context: context,
    );
  }

  List<Widget> _calcPopupMenuItems(BuildContext context) {
    if (_wallet.watchOnly == true) {
      return [
        PopupMenuButton(
          onSelected: (dynamic value) => _selectPopUpMenuItem(value),
          itemBuilder: (_) {
            return [
              PopupMenuItem(
                value: 'change_title',
                child: ListTile(
                  leading: Icon(
                    Icons.edit,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                  title: Text(
                    AppLocalizations.instance.translate(
                      'wallet_pop_menu_change_title',
                    ),
                  ),
                ),
              ),
              PopupMenuItem(
                value: 'reset_wallet',
                child: ListTile(
                  leading: Icon(
                    Icons.restore,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                  title: Text(
                    AppLocalizations.instance.translate(
                      'sign_reset_button',
                    ),
                  ),
                ),
              ),
              PopupMenuItem(
                value: 'delete_watchonly_wallet',
                child: ListTile(
                  leading: Icon(
                    Icons.delete_forever,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                  title: Text(
                    AppLocalizations.instance.translate(
                      'delete_wallet',
                    ),
                  ),
                ),
              ),
            ];
          },
        ),
      ];
    }
    return [
      PopupMenuButton(
        onSelected: (dynamic value) => _selectPopUpMenuItem(value),
        itemBuilder: (_) {
          return [
            if (_appSettings.camerasAvailble)
              PopupMenuItem(
                value: 'import_wallet',
                child: ListTile(
                  leading: Icon(
                    Icons.arrow_circle_down,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                  title: Text(
                    AppLocalizations.instance.translate(
                      'wallet_pop_menu_paperwallet',
                    ),
                  ),
                ),
              ),
            PopupMenuItem(
              value: 'import_wif',
              child: ListTile(
                leading: Icon(
                  Icons.arrow_circle_down,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                title: Text(
                  AppLocalizations.instance.translate(
                    'wallet_pop_menu_wif',
                  ),
                ),
              ),
            ),
            PopupMenuItem(
              value: 'message_signing',
              child: ListTile(
                leading: Icon(
                  Icons.key,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                title: Text(
                  AppLocalizations.instance.translate(
                    'wallet_pop_menu_signing',
                  ),
                ),
              ),
            ),
            PopupMenuItem(
              value: 'verification',
              child: ListTile(
                leading: Icon(
                  Icons.fact_check,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                title: Text(
                  AppLocalizations.instance.translate(
                    'wallet_pop_menu_verification',
                  ),
                ),
              ),
            ),
            PopupMenuItem(
              value: 'transaction_signing',
              child: ListTile(
                leading: Icon(
                  Icons.key,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                title: Text(
                  AppLocalizations.instance.translate(
                    'wallet_pop_menu_signing_transactions',
                  ),
                ),
              ),
            ),
            PopupMenuItem(
              value: 'change_title',
              child: ListTile(
                leading: Icon(
                  Icons.edit,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                title: Text(
                  AppLocalizations.instance.translate(
                    'wallet_pop_menu_change_title',
                  ),
                ),
              ),
            ),
            PopupMenuItem(
              value: 'reset_wallet',
              child: ListTile(
                leading: Icon(
                  Icons.restore,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                title: Text(
                  AppLocalizations.instance.translate(
                    'sign_reset_button',
                  ),
                ),
              ),
            ),
            PopupMenuItem(
              value: 'hide_wallet',
              child: ListTile(
                leading: Icon(
                  _wallet.hidden == false
                      ? Icons.visibility_off
                      : Icons.visibility,
                  color: Theme.of(context).colorScheme.secondary,
                ),
                title: Text(
                  AppLocalizations.instance.translate(
                    _wallet.hidden ? 'unhide_wallet' : 'hide_wallet',
                  ),
                ),
              ),
            ),
          ];
        },
      ),
    ];
  }

  BottomNavigationBar _calcBottomNavBar(BuildContext context) {
    final bgColor = Theme.of(context).primaryColor;
    return BottomNavigationBar(
      unselectedItemColor: Theme.of(context).disabledColor,
      selectedItemColor: Colors.white,
      onTap: (index) {
        if (_wallet.watchOnly == true) {
          if (index == 0 || index == 3) {
            return;
          }
        }
        changeTab(WalletTab.values[index]);
      },
      currentIndex: _selectedTab.index,
      items: [
        BottomNavigationBarItem(
          icon: _wallet.watchOnly
              ? const SizedBox()
              : const Icon(Icons.download_rounded),
          label:
              AppLocalizations.instance.translate('wallet_bottom_nav_receive'),
          backgroundColor: bgColor,
        ),
        BottomNavigationBarItem(
          icon: const Icon(Icons.list_rounded),
          tooltip: 'Transactions',
          label: AppLocalizations.instance.translate('wallet_bottom_nav_tx'),
          backgroundColor: bgColor,
        ),
        BottomNavigationBarItem(
          tooltip: 'Address Book',
          icon: const Icon(Icons.menu_book_rounded),
          label: AppLocalizations.instance.translate('wallet_bottom_nav_addr'),
          backgroundColor: bgColor,
        ),
        BottomNavigationBarItem(
          icon: _wallet.watchOnly
              ? const SizedBox()
              : const Icon(Icons.upload_rounded),
          label: AppLocalizations.instance.translate('wallet_bottom_nav_send'),
          backgroundColor: bgColor,
        ),
      ],
    );
  }

  Widget _calcBody() {
    Widget body;
    switch (_selectedTab) {
      case WalletTab.receive:
        body = Expanded(
          child: ReceiveTab(
            connectionState: _connectionState,
            wallet: _wallet,
            unusedAddress: _unusedAddress,
          ),
        );
        break;
      case WalletTab.transactions:
        body = Expanded(
          child: TransactionList(
            walletTransactions: _walletTransactions,
            wallet: _wallet,
            connectionState: _connectionState,
          ),
        );
        break;
      case WalletTab.addresses:
        body = Expanded(
          child: _wallet.watchOnly
              ? AddressesTabWatchOnly(
                  walletName: _wallet.name,
                  walletAddresses: _wallet.addresses,
                  changeTab: changeTab,
                  searchString: _searchString,
                )
              : AddressTab(
                  walletName: _wallet.name,
                  walletAddresses: _wallet.addresses,
                  changeTab: changeTab,
                ),
        );
        break;
      case WalletTab.send:
        body = Expanded(
          child: SendTab(
            address: _address,
            label: _label,
            wallet: _wallet,
            connectionState: _connectionState,
            changeTab: changeTab,
          ),
        );
        break;
    }
    return body;
  }

  AppBarWithSearchSwitch addressTabWatchOnlySearchAppBar() {
    return AppBarWithSearchSwitch(
      closeOnSubmit: true,
      clearOnClose: true,
      fieldHintText: AppLocalizations.instance.translate('search_address'),
      onChanged: (text) {
        setState(() {
          _searchString = text;
        });
      },
      onCleared: () => setState(() {
        _searchString = '';
      }),
      appBarBuilder: (context) {
        return AppBar(
          centerTitle: true,
          title: Text(
            AppLocalizations.instance.translate('search_address'),
          ),
          actions: const [
            AppBarSearchButton(),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: _calcBottomNavBar(context),
      appBar: _selectedTab == WalletTab.addresses && _wallet.watchOnly
          ? addressTabWatchOnlySearchAppBar()
          : AppBar(
              centerTitle: true,
              elevation: 1,
              title: Text(_wallet.title),
              actions: _calcPopupMenuItems(context),
            ),
      body: _initial
          ? const Center(
              child: LoadingIndicator(),
            )
          : Container(
              color: Theme.of(context).primaryColor,
              child: Column(
                children: [
                  _calcBody(),
                ],
              ),
            ),
    );
  }

  // TODO wallet list: make larger list prettier
}

enum WalletTab {
  receive,
  transactions,
  addresses,
  send,
}

Future<void> titleEditDialog(
  BuildContext context,
  CoinWallet wallet,
) async {
  var textFieldController = TextEditingController();
  textFieldController.text = wallet.title;
  return showDialog(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: Text(
          AppLocalizations.instance.translate(
            'wallet_title_edit',
          ),
          textAlign: TextAlign.center,
        ),
        content: TextField(
          controller: textFieldController,
          maxLength: 20,
          decoration: InputDecoration(
            hintText: AppLocalizations.instance.translate(
              'wallet_title_edit_new_title',
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () {
              Navigator.pop(context);
            },
            child: Text(
              AppLocalizations.instance
                  .translate('server_settings_alert_cancel'),
            ),
          ),
          TextButton(
            onPressed: () {
              context.read<WalletProvider>().updateWalletTitle(
                    identifier: wallet.name,
                    newTitle: textFieldController.text,
                  );
              Navigator.pop(context);
            },
            child: Text(
              AppLocalizations.instance.translate('jail_dialog_button'),
            ),
          ),
        ],
      );
    },
  );
}
