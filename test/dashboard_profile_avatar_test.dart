import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:eldercare_ai/widgets/dashboard_profile_avatar.dart';

void main(){
 testWidgets('dashboard loads cached photo and refreshes after Profile saves', (tester) async {
  final dir=(await tester.runAsync(()=>Directory.systemTemp.createTemp('avatar_test_')))!;
  final png=base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=');
  final first=(await tester.runAsync(()=>File('${dir.path}/first.png').writeAsBytes(png)))!;
  final second=(await tester.runAsync(()=>File('${dir.path}/second.png').writeAsBytes([...png,0])))!;
  SharedPreferences.setMockInitialValues({'profile_image_test':first.path});
  await tester.runAsync(() async {await tester.pumpWidget(const MaterialApp(home:DashboardProfileAvatar(phone:'test',initials:'AB')));await Future<void>.delayed(const Duration(milliseconds:100));});
  await tester.pump();
  final original=tester.widget<Image>(find.byType(Image)).image as MemoryImage;
  expect(original.bytes.length,png.length);
  await tester.runAsync(() async {final p=await SharedPreferences.getInstance();await p.setString('profile_image_test',second.path);profilePhotoRevision.value++;await Future<void>.delayed(const Duration(milliseconds:100));});
  await tester.pump();
  final updated=tester.widget<Image>(find.byType(Image)).image as MemoryImage;
  expect(updated.bytes.length,png.length+1);
  await tester.pumpWidget(const SizedBox());await tester.runAsync(()=>dir.delete(recursive:true));
 });
}
