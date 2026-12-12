import 'dart:math';

import 'package:coinlib_flutter/coinlib_flutter.dart';

import 'coin.dart';

class AvailableCoins {
  static final Map<String, Coin> _availableCoinList = {
    'peercoin': Coin(
      name: 'peercoin',
      displayName: 'Peercoin',
      uriCode: 'peercoin',
      letterCode: 'PPC',
      iconPath: 'assets/icon/ppc-icon-48.png',
      iconPathTransparent: 'assets/icon/ppc-icon-white-48.png',
      networkType: Network.mainnet,
      coinbaseMaturity: 500,
      opreturnSize: 256,
      fractions: 6,
      minimumTxValue: 10000,
      fixedFee: true,
      fixedFeePerKb: 0.01,
      explorerUrl: 'https://blockbook.peercoin.net',
      genesisHash:
          '0000000032fe677166d54963b62a4677d8957e87c508eaa4fd7eb1c880cd27e3',
      txVersion: 3,
      electrumRequiredProtocol: 1.4,
      electrumServers: [
        'wss://electrum.peercoinexplorer.net:50004',
        'wss://allingas.peercoinexplorer.net:50004',
      ],
      marismaServers: [
        ('marisma.ppc.lol', 8443),
      ],
    ),
    'peercoinTestnet': Coin(
      name: 'peercoinTestnet',
      displayName: 'Peercoin Testnet',
      uriCode: 'peercoin',
      letterCode: 'tPPC',
      iconPath: 'assets/icon/ppc-icon-48-grey.png',
      iconPathTransparent: 'assets/icon/ppc-icon-48-grey.png',
      networkType: Network.testnet,
      coinbaseMaturity: 60,
      opreturnSize: 256,
      fixedFee: true,
      fractions: 6,
      minimumTxValue: 10000,
      fixedFeePerKb: 0.01,
      explorerUrl: 'https://tblockbook.peercoin.net',
      genesisHash:
          '00000001f757bb737f6596503e17cd17b0658ce630cc727c0cca81aec47c9f06',
      txVersion: 3,
      electrumRequiredProtocol: 1.4,
      electrumServers: [
        'wss://testnet-electrum.peercoinexplorer.net:50009',
        'wss://allingas.peercoinexplorer.net:50009',
      ],
      marismaServers: [
        ('test-marisma.ppc.lol', 2096),
      ],
    ),
  };

  static Map<String, Coin> get availableCoins {
    return _availableCoinList;
  }

  // ignore: non_constant_identifier_names
  static final Map<String, String> _ROASTIconPaths = {
    'peercoin': 'assets/icon/roast-icon-64.png',
    'peercoinTestnet': 'assets/icon/roast-icon-64-grey.png',
  };

  static String getROASTIconPath(String identifier) {
    final coin = identifier.split('_').first;
    return _ROASTIconPaths[coin]!;
  }

  static Coin getSpecificCoin(String identifier) {
    final coin = identifier.split('_').first;
    if (_availableCoinList.containsKey(coin)) {
      return _availableCoinList[coin]!;
    } else {
      throw Exception('Coin not found');
    }
  }

  static int getDecimalProduct({
    required String identifier,
  }) {
    return pow(
      10,
      getSpecificCoin(identifier).fractions,
    ).toInt();
  }
}
