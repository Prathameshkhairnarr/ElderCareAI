import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/services/shake_pattern_detector.dart';
import 'package:eldercare_ai/services/sos_countdown.dart';
import 'package:eldercare_ai/models/sos_popup_window.dart';
import 'package:eldercare_ai/models/alert_model.dart';

void main(){
 final now=DateTime.utc(2026,12,10);
 test('rest, sustained acceleration and one bump cannot trigger SOS',(){
  final d=ShakePatternDetector();
  for(var i=0;i<40;i++){expect(d.add(0,0,9.8,now.add(Duration(milliseconds:i*20))),false);}
  for(var i=0;i<40;i++){expect(d.add(22,0,0,now.add(Duration(milliseconds:1000+i*20))),false);}
  expect(d.add(0,0,100,now.add(const Duration(seconds:2))),false);
 });
 test('four separated peaks trigger once; stale peaks do not accumulate',(){
  final d=ShakePatternDetector();
  for(var i=0;i<4;i++){final t=now.add(Duration(milliseconds:i*300));d.add(0,0,9.8,t);expect(d.add(22,0,0,t.add(const Duration(milliseconds:50))),i==3);}
  d.reset();for(var i=0;i<4;i++){final t=now.add(Duration(seconds:i*3));d.add(0,0,9.8,t);expect(d.add(22,0,0,t.add(const Duration(milliseconds:50))),false);}
 });
 testWidgets('countdown sends exactly once after ten seconds', (tester)async{
  var sends=0;final c=SosCountdown(onSend:()async{sends++;});c.start();
  await tester.pump(const Duration(seconds:9));expect(sends,0);expect(c.remaining,1);
  await tester.pump(const Duration(seconds:1));expect(sends,1);expect(c.active,false);
  await tester.pump(const Duration(seconds:20));expect(sends,1);c.dispose();
 });
 testWidgets('cancellation and practice never send an SOS', (tester)async{
  var sends=0;final c=SosCountdown(onSend:()async{sends++;});c.start();await tester.pump(const Duration(seconds:5));c.cancel();await tester.pump(const Duration(seconds:10));expect(sends,0);
  c.start(test:true);await tester.pump(const Duration(seconds:10));expect(sends,0);expect(c.result,contains('Practice complete'));c.dispose();
 });
 test('popup expires at exactly two minutes, survives refresh and does not replay old alerts',(){
  AlertModel a(int id,DateTime date,{bool read=false})=>AlertModel(id:id,type:'sos',title:'SOS',details:'',severity:'critical',isRead:read,createdAt:date,elderId:1);
  final alerts=[a(1,now),a(2,now.subtract(const Duration(days:1)))];final w=SosPopupWindow();w.observe(alerts,now);
  expect(w.visible(alerts,now).map((a)=>a.id),[1]);w.observe(alerts,now.add(const Duration(seconds:60)));
  expect(w.visible(alerts,now.add(const Duration(seconds:119))).length,1);
  expect(w.visible(alerts,now.add(const Duration(seconds:120))),isEmpty);
  final restored=SosPopupWindow(Map.of(w.firstSeen));restored.observe(alerts,now.add(const Duration(seconds:121)));expect(restored.visible(alerts,now.add(const Duration(seconds:121))),isEmpty);
  expect(w.visible([a(1,now,read:true)],now),isEmpty);
 });
}
