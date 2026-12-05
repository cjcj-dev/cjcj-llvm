; RUN: opt --opaque-pointers -passes=cj-rssce -verify-each -S %s | FileCheck %s

%S = type { i64, i64 }
declare void @inspect_slot(ptr nocapture readonly) readonly
declare i64 @observe(ptr nocapture readonly) readonly
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)

; A readonly user of the source slot is a call argument. The callee operand
; is outside the argument list and has no parameter attributes.
; CHECK-LABEL: define i64 @read_copy(
; CHECK: [[ARG:%.*]] = getelementptr inbounds i8, ptr %src, i64 0
; CHECK: call i64 @observe(ptr [[ARG]])
define i64 @read_copy() {
  %record = alloca %S
  %slot = alloca ptr
  store ptr %record, ptr %slot
  call void @inspect_slot(ptr readonly %slot)
  %src = load ptr, ptr %slot
  %dest = alloca %S
  call void @llvm.memcpy.p0.p0.i64(ptr %dest, ptr %src, i64 16, i1 false)
  %result = call i64 @observe(ptr %dest)
  ret i64 %result
}
