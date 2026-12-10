import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/models/guardian_counts.dart';
import 'package:eldercare_ai/models/task_model.dart';
import 'package:eldercare_ai/models/alert_model.dart';
void main(){
 final elder=ElderStatsModel(id:1,elderName:'E',elderPhone:'',riskScore:0,unreadAlertsCount:0,recentAlerts:[]);
 TaskModel task(int elderId,String status)=>TaskModel(id:1,guardianId:2,elderId:elderId,title:'Task',taskType:'custom',iconKey:'',recurrence:'once',status:status,priority:'normal',createdAt:DateTime.now());
 AlertModel alert(bool read)=>AlertModel(id:1,type:'sos',title:'SOS',details:'',severity:'high',isRead:read,createdAt:DateTime.now(),elderId:1);
 test('counts exclude completed tasks, reviewed SOS and unlinked records',(){
 final counts=GuardianCounts.fromRecords([elder],[task(1,'pending'),task(1,'done'),task(9,'pending')],[alert(false),alert(true)],[{'elder_id':1,'status':'approved','veda_enabled':true,'veda_approved':true}]);
 expect([counts.elders,counts.pendingTasks,counts.pendingSos,counts.vedaConnections],[1,1,1,1]);
 final removed=GuardianCounts.fromRecords([], [task(1,'pending')],[alert(false)],[]);
 expect([removed.elders,removed.pendingTasks,removed.pendingSos],[0,0,0]);
 });
 test('completion and acknowledgement immediately remove pending counts',(){
 final c=GuardianCounts.fromRecords([elder],[task(1,'done')],[alert(true)],[]);
 expect(c.pendingTasks,0);expect(c.pendingSos,0);
 });
}
