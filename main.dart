import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return const MaterialApp(home: WatchlistScreen());
  }
}

class WatchlistScreen extends StatefulWidget {
  const WatchlistScreen({super.key});
  @override
  State<WatchlistScreen> createState() => _WatchlistScreenState();
}

class _WatchlistScreenState extends State<WatchlistScreen> {
  List<dynamic> allStocks = []; 
  List<Map<String, dynamic>> watchlist = []; 
  
  bool isLoading = true;
  String errorMessage = "";
  Timer? notificationTimer;
  Map<String, TextEditingController> alertControllers = {};

  @override
  void initState() {
    super.initState();
    loadAppData();
    
    // Poll for triggered alerts every 5 seconds
    notificationTimer = Timer.periodic(const Duration(seconds: 5), (timer) {
      checkNotifications();
    });
  }

  @override
  void dispose() {
    notificationTimer?.cancel();
    for (var controller in alertControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  // Load the master list AND the saved watchlist from DB on startup
  Future<void> loadAppData() async {
    try {
      // 1. Fetch all symbols for search
      var res1 = await http.get(Uri.parse('http://127.0.0.1:5000/api/all-symbols'));
      if (res1.statusCode == 200) {
        allStocks = jsonDecode(res1.body);
      }

      // 2. Fetch saved watchlist from SQLite
      var res2 = await http.get(Uri.parse('http://127.0.0.1:5000/api/watchlist'));
      if (res2.statusCode == 200) {
        List<dynamic> savedSymbols = jsonDecode(res2.body);
        
        // For each saved symbol, find its name and fetch its price
        for (var sym in savedSymbols) {
          var stockData = allStocks.firstWhere((s) => s['symbol'] == sym, orElse: () => null);
          String name = stockData != null ? (stockData['name'] ?? 'Unknown').toString() : 'Unknown';
          
          watchlist.add({
            'symbol': sym,
            'name': name,
            'price': null,
            'isLoadingPrice': true,
            'alert_target': null,
          });
          alertControllers[sym] = TextEditingController();
          
          // Fetch price and active alerts for this stock
          fetchLivePrice(sym);
        }
      }

      setState(() {
        isLoading = false;
      });
    } catch (e) {
      setState(() {
        errorMessage = "Failed to connect to Flask. Is it running?";
        isLoading = false;
      });
    }
  }

  void addStock(Map<String, dynamic> stock) async {
    String symbol = stock['symbol'].toString();
    if (watchlist.any((s) => s['symbol'] == symbol)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stock already in watchlist!')));
      return;
    }

    setState(() {
      watchlist.add({
        'symbol': symbol,
        'name': (stock['name'] ?? 'Unknown').toString(),
        'price': null,
        'isLoadingPrice': true,
        'alert_target': null,
      });
      alertControllers[symbol] = TextEditingController();
    });

    // Save to Database
    await http.post(
      Uri.parse('http://127.0.0.1:5000/api/watchlist'),
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({"symbol": symbol}),
    );

    fetchLivePrice(symbol);
  }

  void removeStock(String symbol) async {
    setState(() {
      watchlist.removeWhere((s) => s['symbol'] == symbol);
      alertControllers[symbol]?.dispose();
      alertControllers.remove(symbol);
    });

    // Remove from Database (and clear any alerts)
    await http.delete(Uri.parse('http://127.0.0.1:5000/api/watchlist/$symbol'));
  }

  Future<void> fetchLivePrice(String symbol) async {
    var url = Uri.parse('http://127.0.0.1:5000/api/stock/$symbol');
    try {
      var response = await http.get(url);
      if (response.statusCode == 200) {
        var data = jsonDecode(response.body);
        double? parsedPrice = double.tryParse(data['price'].toString());
        double? parsedAlert = data['active_alert'] != null ? double.tryParse(data['active_alert'].toString()) : null;
        
        setState(() {
          int index = watchlist.indexWhere((s) => s['symbol'] == symbol);
          if (index != -1) {
            watchlist[index]['price'] = parsedPrice;
            watchlist[index]['isLoadingPrice'] = false;
            watchlist[index]['alert_target'] = parsedAlert;
          }
        });
      }
    } catch (e) {
      setState(() {
        int index = watchlist.indexWhere((s) => s['symbol'] == symbol);
        if (index != -1) watchlist[index]['isLoadingPrice'] = false;
      });
    }
  }

  Future<void> setAlert(String symbol, String priceText) async {
    if (priceText.isEmpty) return;

    var url = Uri.parse('http://127.0.0.1:5000/api/alert');
    try {
      var response = await http.post(
        url,
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"symbol": symbol, "target_price": double.parse(priceText)}),
      );

      if (response.statusCode == 200) {
        setState(() {
          int index = watchlist.indexWhere((s) => s['symbol'] == symbol);
          if (index != -1) {
            watchlist[index]['alert_target'] = double.parse(priceText);
            alertControllers[symbol]?.clear();
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Alert saved to Database!'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to set alert'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> checkNotifications() async {
    try {
      var response = await http.get(Uri.parse('http://127.0.0.1:5000/api/notifications'));
      if (response.statusCode == 200) {
        List<dynamic> notes = jsonDecode(response.body);
        if (notes.isNotEmpty) {
          for (var note in notes) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(note['message']), backgroundColor: Colors.red, duration: const Duration(seconds: 5)),
            );
            fetchLivePrice(note['symbol']);
          }
        }
      }
    } catch (e) {}
  }

  void _showSearchSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext context) {
        String searchQuery = "";
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setSheetState) {
            List<dynamic> filtered = allStocks.where((stock) {
              final symbol = stock['symbol'].toString().toLowerCase();
              final name = (stock['name'] ?? '').toString().toLowerCase(); 
              final query = searchQuery.toLowerCase();
              return symbol.contains(query) || name.contains(query);
            }).toList();

            return FractionallySizedBox(
              heightFactor: 0.85,
              child: Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Container(width: 40, height: 5, decoration: BoxDecoration(color: Colors.grey[300], borderRadius: BorderRadius.circular(10))),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16.0),
                      child: TextField(
                        autofocus: true,
                        decoration: const InputDecoration(hintText: 'Search by symbol or name...', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
                        onChanged: (value) => setSheetState(() => searchQuery = value),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final stock = filtered[index];
                          return ListTile(
                            title: Text((stock['symbol'] ?? 'N/A').toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: Text((stock['name'] ?? 'No Name').toString()),
                            trailing: const Icon(Icons.add_circle, color: Colors.green),
                            onTap: () {
                              addStock(stock);
                              Navigator.pop(context); 
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PSX Watchlist (Database)'), backgroundColor: Colors.green),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage.isNotEmpty
              ? Center(child: Text(errorMessage, style: const TextStyle(color: Colors.red)))
              : watchlist.isEmpty
                  ? const Center(child: Text("Database is empty.\nTap '+' to add a stock.", textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Colors.grey)))
                  : ListView.builder(
                      padding: const EdgeInsets.all(10),
                      itemCount: watchlist.length,
                      itemBuilder: (context, index) {
                        return _buildStockCard(watchlist[index]);
                      },
                    ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showSearchSheet,
        backgroundColor: Colors.green,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Add Stock', style: TextStyle(color: Colors.white)),
      ),
    );
  }

  Widget _buildStockCard(Map<String, dynamic> item) {
    String symbol = item['symbol'];
    double? price = item['price'];
    double? alertTarget = item['alert_target'];
    bool isLoading = item['isLoadingPrice'];

    return Card(
      elevation: 3,
      margin: const EdgeInsets.only(bottom: 15),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(symbol, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.green)),
                      Text(item['name'], style: const TextStyle(fontSize: 12, color: Colors.grey), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () => removeStock(symbol),
                  tooltip: 'Remove from watchlist',
                ),
              ],
            ),
            const Divider(),
            if (isLoading)
              const Center(child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator()))
            else if (price != null)
              Center(child: Text("Rs ${price.toStringAsFixed(2)}", style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold))),
            
            const SizedBox(height: 15),

            if (!isLoading && price != null)
              alertTarget != null
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.orange.shade100, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.orange)),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.notifications_active, color: Colors.orange, size: 20),
                          const SizedBox(width: 8),
                          Text("Watching for: Rs ${alertTarget.toStringAsFixed(2)}", style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.orange)),
                        ],
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: alertControllers[symbol],
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(isDense: true, labelText: 'Target Price', border: OutlineInputBorder(), prefixText: 'Rs '),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton(
                          onPressed: () => setAlert(symbol, alertControllers[symbol]?.text ?? ''),
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.blue, foregroundColor: Colors.white),
                          child: const Text('Set'),
                        ),
                      ],
                    ),
          ],
        ),
      ),
    );
  }
}