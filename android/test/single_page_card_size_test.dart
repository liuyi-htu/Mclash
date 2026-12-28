import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/add_node_page.dart';

void main() {
  for (final tapTargetSize in MaterialTapTargetSize.values) {
    testWidgets(
      'DIRECT and REJECT cards match regular card height ($tapTargetSize)',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              materialTapTargetSize: tapTargetSize,
            ),
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ProxyNodeCardBody(
                    key: const ValueKey('regular'),
                    title: 'Hong Kong',
                    nodeDetails: const {
                      'type': 'vmess',
                      'server': 'example.com',
                      'port': 443,
                    },
                    compact: true,
                    onShare: () {},
                    onEdit: () {},
                    onDelete: () {},
                  ),
                  const ProxyNodeCardBody(
                    key: ValueKey('direct'),
                    title: '直连',
                    nodeDetails: {'type': 'direct', 'server': 'DIRECT'},
                    compact: true,
                    showShare: false,
                    showEdit: false,
                    showDelete: false,
                  ),
                  const ProxyNodeCardBody(
                    key: ValueKey('reject'),
                    title: 'REJECT',
                    compact: true,
                    showShare: false,
                    showEdit: false,
                    showDelete: false,
                  ),
                ],
              ),
            ),
          ),
        );

        final regularHeight =
            tester.getSize(find.byKey(const ValueKey('regular'))).height;
        final directHeight =
            tester.getSize(find.byKey(const ValueKey('direct'))).height;
        final rejectHeight =
            tester.getSize(find.byKey(const ValueKey('reject'))).height;

        expect(directHeight, regularHeight);
        expect(rejectHeight, regularHeight);
      },
    );
  }
}
