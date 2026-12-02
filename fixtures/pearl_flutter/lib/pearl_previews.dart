import 'package:flutter/material.dart';

// @Preview(name: 'Header', group: 'Pearl', widthDp: 360, heightDp: 220)
Widget pearlHeaderPreview() => const PearlHeader();

// @Preview(name: 'Taro Milk Tea', group: 'Cards', widthDp: 250, heightDp: 290)
Widget drinkCardPreview() => const DrinkCard(
      name: 'Taro Milk Tea',
      price: r'$5.50',
    );

// @Preview(name: 'Interactive Cup', group: 'Interactive', widthDp: 320, heightDp: 240)
class InteractiveCounterPreview extends StatefulWidget {
  const InteractiveCounterPreview({super.key});

  @override
  State<InteractiveCounterPreview> createState() =>
      _InteractiveCounterPreviewState();
}

// @Preview(name: 'Menu List', group: 'Menu', device: 'ip18pro', showSystemUi: true)
class MenuListPreview extends StatefulWidget {
  const MenuListPreview({super.key});

  @override
  State<MenuListPreview> createState() => _MenuListPreviewState();
}

class _MenuListPreviewState extends State<MenuListPreview> {
  final TextEditingController _noteController = TextEditingController();

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _noteController,
              decoration: const InputDecoration(
                hintText: 'Order note',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemExtent: 64,
              itemCount: 30,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Drink Item $index',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InteractiveCounterPreviewState extends State<InteractiveCounterPreview> {
  int _cups = 0;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _cups.isEven ? const Color(0xFFFFFFFF) : const Color(0xFFE6F4EF),
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'Cups: $_cups',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => setState(() => _cups++),
            child: const Text('Add Cup'),
          ),
        ],
      ),
    );
  }
}

class PearlHeader extends StatelessWidget {
  const PearlHeader({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFF0E6B4F),
      padding: const EdgeInsets.all(24),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            'Pearl',
            style: TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Hi, Jamie',
            style: TextStyle(color: Colors.white70, fontSize: 16),
          ),
        ],
      ),
    );
  }
}

class DrinkCard extends StatelessWidget {
  const DrinkCard({
    super.key,
    required this.name,
    required this.price,
  });

  final String name;
  final String price;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF6F6F5),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            name,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            price,
            style: const TextStyle(fontSize: 14, color: Color(0xFF0E6B4F)),
          ),
        ],
      ),
    );
  }
}
