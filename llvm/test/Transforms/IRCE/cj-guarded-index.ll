; RUN: opt --cangjie-pipeline -passes=irce -verify-each -S %s | FileCheck %s
; RUN: sed 's/add nuw i64 %j, 1/add i64 %j, 2/' %s | opt --cangjie-pipeline -passes=irce -verify-each -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/ = zext/ = sext/' %s | opt --cangjie-pipeline -passes=irce -verify-each -S | FileCheck %s --check-prefix=KEEP

; CHECK-LABEL: @guarded(
; CHECK: header:
; CHECK: br i1 true, label %body, label %fail
; CHECK-NOT: postloop
; CHECK: ret void
; KEEP-LABEL: @guarded(
; KEEP: br i1 {{%.*}}, label %{{.*}}, label %fail
define void @guarded(i32 %begin, i64 %length, ptr %p) gc "cangjie" {
entry:
  %start = zext i32 %begin to i64
  %enter = icmp slt i64 %start, %length
  br i1 %enter, label %pre, label %exit
pre:
  br label %header
header:
  %j = phi i64 [ %start, %pre ], [ %next, %body ]
  %valid = icmp ult i64 %j, %length
  br i1 %valid, label %body, label %fail
body:
  %slot = getelementptr i64, ptr %p, i64 %j
  store i64 %j, ptr %slot
  %next = add nuw i64 %j, 1
  %more = icmp slt i64 %next, %length
  br i1 %more, label %header, label %exit
fail:
  call void @raise()
  unreachable
exit:
  ret void
}

; Both edges reach the header, so %more cannot guard the next index.
; CHECK-LABEL: @both_edges_back(
; CHECK: %valid = icmp ult i64 %j, %length
; CHECK: br i1 %valid, label %body, label %fail
define void @both_edges_back(i64 %length, ptr %p) gc "cangjie" {
entry:
  %enter = icmp slt i64 0, %length
  br i1 %enter, label %pre, label %exit
pre:
  br label %header
header:
  %j = phi i64 [ 0, %pre ], [ %next, %body ], [ %next, %body ]
  %valid = icmp ult i64 %j, %length
  br i1 %valid, label %body, label %fail
body:
  %slot = getelementptr i64, ptr %p, i64 %j
  store i64 %j, ptr %slot
  %next = add nuw i64 %j, 1
  %more = icmp slt i64 %next, %length
  br i1 %more, label %header, label %header
fail:
  call void @raise()
  unreachable
exit:
  ret void
}

declare void @raise()
