import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/widgets/shake_sos_overlay.dart';
import 'package:eldercare_ai/services/shake_detector_service.dart';
void main(){
 testWidgets('elder practice overlay can be cancelled without sending', (tester)async{
  final c=ShakeDetectorService().countdown;
  await tester.pumpWidget(const MaterialApp(home:ShakeSosOverlay(child:Scaffold(body:Text('Elder profile')))));
  c.start(test:true);await tester.pump();
  expect(find.text('Practice countdown'),findsOneWidget);
  expect(find.textContaining('No alerts will be sent'),findsOneWidget);
  await tester.tap(find.text('I’m OK · Cancel'));await tester.pump();
  expect(c.active,false);expect(find.text('Practice countdown'),findsNothing);
  expect(c.result,'Cancelled — no SOS sent');
  await tester.pumpWidget(const SizedBox());
 });
}
