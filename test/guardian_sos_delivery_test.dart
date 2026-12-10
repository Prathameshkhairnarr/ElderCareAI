import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:eldercare_ai/services/guardian_sos_delivery.dart';
import 'package:eldercare_ai/models/alert_model.dart';
void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 test('fresh SOS creates one notification; historical and repeated alerts do not',()async{
  debugDefaultTargetPlatformOverride=TargetPlatform.android;
  SharedPreferences.setMockInitialValues({});
  final calls=<MethodCall>[];
  const channel=MethodChannel('dexterous.com/flutter/local_notifications');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,(call)async{calls.add(call);return call.method=='initialize'?true:null;});
  AlertModel a(int id,DateTime time)=>AlertModel(id:id,type:'sos',title:'SOS',details:'Motion alert',severity:'critical',isRead:false,createdAt:time,elderId:1);
  final list=[a(7,DateTime.now().subtract(const Duration(seconds:1))),a(8,DateTime.now().subtract(const Duration(days:1)))];
  try{await GuardianSosDelivery.deliver(list,2);await GuardianSosDelivery.deliver(list,2);expect(calls.where((c)=>c.method=='show').length,1);}finally{debugDefaultTargetPlatformOverride=null;TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,null);}
 });
}
