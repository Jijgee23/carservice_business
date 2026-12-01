import 'package:flutter/material.dart';
import 'package:carservice_business/features/customers/presentation/screens/customer_search_tab.dart';
import 'package:carservice_business/features/vehicles/presentation/screens/vehicle_search_tab.dart';

/// Which tab [SearchScreen] opens on.
enum SearchTab {
  customers,
  vehicles;

  /// `/search?tab=vehicles` — anything else opens the customer tab.
  static SearchTab fromQuery(String? value) =>
      value == 'vehicles' ? vehicles : customers;
}

class SearchScreen extends StatelessWidget {
  const SearchScreen({super.key, this.initialTab = SearchTab.customers});

  /// The «Дугаар хайх» shortcut opens straight on [SearchTab.vehicles]; the
  /// opening tab's search box takes focus so staff can type at once.
  final SearchTab initialTab;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab.index,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Хайлт'),
          bottom: const TabBar(
            tabs: [
              Tab(
                icon: Icon(Icons.person_outline, size: 18),
                text: 'Үйлчлүүлэгч',
              ),
              Tab(
                icon: Icon(Icons.directions_car_outlined, size: 18),
                text: 'Машин',
              ),
            ],
          ),
        ),
        // Both tabs now live in their own feature folders and are driven by
        // their list controllers: the customer tab by P3-F2, the vehicle tab
        // by the P3-F3 follow-up. Neither reaches DiagnosticService any more.
        body: TabBarView(
          children: [
            CustomerSearchTab(autofocus: initialTab == SearchTab.customers),
            VehicleSearchTab(autofocus: initialTab == SearchTab.vehicles),
          ],
        ),
      ),
    );
  }
}
