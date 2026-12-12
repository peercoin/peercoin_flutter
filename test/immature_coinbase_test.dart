import 'dart:io';
import 'dart:typed_data';

import 'package:coinlib_flutter/coinlib_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mockito/mockito.dart';
import 'package:peercoin/models/hive/coin_wallet.dart';
import 'package:peercoin/models/hive/wallet_address.dart';
import 'package:peercoin/models/hive/wallet_transaction.dart';
import 'package:peercoin/models/hive/wallet_utxo.dart';
import 'package:peercoin/providers/encrypted_box_provider.dart';
import 'package:peercoin/providers/wallet_provider.dart';

class MockHiveBox extends Mock implements EncryptedBoxProvider {
  @override
  Future<Uint8List?> get key async => Uint8List(32);

  @override
  Future<Box?> getGenericBox(String name) async => await Hive.openBox(name);

  @override
  Future<Box<CoinWallet>> getWalletBox() async =>
      await Hive.openBox<CoinWallet>('wallets');
}

// Regression tests for https://github.com/peercoin/peercoin_flutter/issues/325
// Coinbase/coinstake outputs must not be selected (or counted as spendable)
// before they reached COINBASE_MATURITY (500 confirmations on mainnet).
void main() async {
  const walletName = 'peercoin';
  const coinValue = 1000000; // 1 PPC
  const regularValue = 500000; // 0.5 PPC
  const regularHash =
      '6c0e78d2a2bdc8777e2bb9c30cd25b58a1fb18c7ca55b89a1e179c288da99efd';
  const recipient = 'p92W3t7YkKfQEPDb7cG9jQ6iMh7cpKLvwK';

  await loadCoinlib();
  TestWidgetsFlutterBinding.ensureInitialized();

  final wallet = WalletProvider(MockHiveBox());
  final hiveDir = Directory.systemTemp.createTempSync('immature_coinbase_');
  late String address;

  // A coinbase tx paying our address directly, like a mining pool payout.
  Transaction coinbaseTx() => Transaction(
        version: 3,
        inputs: [
          RawInput(
            prevOut: OutPoint(Uint8List(32), 0xffffffff),
            scriptSig: Uint8List.fromList([3, 1, 2, 3]),
          ),
        ],
        outputs: [
          Output.fromAddress(
            BigInt.from(coinValue),
            Address.fromString(address, Network.mainnet),
          ),
        ],
      );

  // A coinstake tx: first output is empty, second output pays our address.
  Transaction coinstakeTx() => Transaction(
        version: 3,
        inputs: [
          RawInput(
            prevOut: OutPoint(Uint8List.fromList(List.filled(32, 7)), 0),
            scriptSig: Uint8List(0),
          ),
        ],
        outputs: [
          Output.fromScriptBytes(BigInt.zero, Uint8List(0)),
          Output.fromAddress(
            BigInt.from(coinValue),
            Address.fromString(address, Network.mainnet),
          ),
        ],
      );

  // Verbose tx as returned by blockchain.transaction.get(txid, true).
  Map verboseTx(Transaction tx, int confirmations) => {
        'txid': tx.txid,
        'hex': tx.toHex(),
        'confirmations': confirmations,
        'blocktime': 1700000000,
        'vout': [
          for (final out in tx.outputs)
            out.scriptPubKey.isEmpty
                ? {
                    'value': 0.0,
                    'scriptPubKey': {'hex': '', 'type': 'nonstandard'},
                  }
                : {
                    'value': out.value.toInt() / 1000000,
                    'scriptPubKey': {'address': address, 'type': 'pubkeyhash'},
                  },
        ],
      };

  Future<void> putUtxos(Transaction generated, int height) => wallet.putUtxos(
        identifier: walletName,
        address: address,
        utxos: [
          // generated output first, so a naive selection would pick it
          {
            'tx_hash': generated.txid,
            'tx_pos': generated.isCoinStake ? 1 : 0,
            'height': height,
            'value': coinValue,
          },
          {
            'tx_hash': regularHash,
            'tx_pos': 1,
            'height': 99,
            'value': regularValue,
          },
        ],
      );

  setUpAll(() async {
    Hive.init(hiveDir.path);
    Hive.registerAdapter(CoinWalletAdapter());
    Hive.registerAdapter(WalletTransactionAdapter());
    Hive.registerAdapter(WalletAddressAdapter());
    Hive.registerAdapter(WalletUtxoAdapter());
    await wallet.init();
    await wallet.addWallet(
      name: walletName,
      title: walletName,
      letterCode: 'PPC',
      isImportedSeed: false,
      watchOnly: false,
      isROAST: false,
    );
    await wallet.generateUnusedAddress(walletName);
    address = wallet.getUnusedAddress(walletName);
  });

  tearDownAll(() async {
    await Hive.close();
    hiveDir.deleteSync(recursive: true);
  });

  for (final (name, build) in [
    ('coinbase', coinbaseTx),
    ('coinstake', coinstakeTx),
  ]) {
    group(name, () {
      late Transaction generated;

      setUpAll(() async {
        generated = build();
        await putUtxos(generated, 1000);
        await wallet.putTx(
          identifier: walletName,
          address: address,
          tx: verboseTx(generated, 271),
          notify: false,
        );
      });

      test('immature output is not part of the spendable balance', () async {
        final w = wallet.getSpecificCoinWallet(walletName);
        expect(w.balance, regularValue);
        expect(w.unconfirmedBalance, coinValue);
      });

      test('immature output is not selected as input', () async {
        final result = await wallet.buildTransaction(
          identifier: walletName,
          fee: 0,
          recipients: {recipient: 100000},
        );
        expect(
          result.inputTx.map((u) => u.hash),
          isNot(contains(generated.txid)),
        );
        expect(result.inputTx.map((u) => u.hash), contains(regularHash));
      });

      test('output becomes spendable once mature', () async {
        await wallet.putTx(
          identifier: walletName,
          address: address,
          tx: verboseTx(generated, 500),
          notify: false,
        );
        await wallet.updateWalletBalance(walletName);
        final w = wallet.getSpecificCoinWallet(walletName);
        expect(w.balance, regularValue + coinValue);

        final result = await wallet.buildTransaction(
          identifier: walletName,
          fee: 0,
          recipients: {recipient: 1200000},
        );
        expect(result.inputTx.map((u) => u.hash), contains(generated.txid));
      });
    });
  }

  test('rejection reason from the server is stored', () async {
    const txid = 'aa';
    const reason =
        'bad-txns-premature-spend-of-coinbase/coinstake, tried to spend coinbase at depth 271';
    wallet.getSpecificCoinWallet(walletName).putTransaction(
          WalletTransaction(
            txid: txid,
            timestamp: 0,
            value: 1,
            fee: 0,
            address: recipient,
            recipients: {recipient: 1},
            direction: 'out',
            broadCasted: false,
            broadcastHex: '',
            confirmations: 0,
            opReturn: '',
          ),
        );
    await wallet.updateRejected(walletName, txid, reason);
    final tx = (await wallet.getWalletTransactions(walletName))
        .firstWhere((tx) => tx.txid == txid);
    expect(tx.confirmations, -1);
    expect(tx.rejectReason, reason);
  });
}
