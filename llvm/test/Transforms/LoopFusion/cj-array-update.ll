; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes='default<O2>' -S %s | FileCheck %s
;
; RUN: opt -passes=cj-array-fusion -verify-each -S %s | FileCheck %s --check-prefix=FUSED
; RUN: sed 's/mul i8 %x, 3/sdiv i8 %x, 3/' %s | opt -passes=cj-array-fusion -verify-each -S | FileCheck %s --check-prefix=FUSED
; RUN: sed 's/add i8 %v/sdiv i8 %v/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/mul i8 %x, 3/srem i8 %x, -1/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/mul i8 %x, 3/udiv i8 %x, 0/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/ptr %initialptr$/ptr addrspace(1) %a/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; POLL //' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; ESCAPE //' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; LIVEOUT //' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%next, 65536/%next, 65535/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed -e 's/65536/4294967297/g' -e 's/64:64:64:64/64:64:64:32/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed -e 's/; OFFSET //' -e '/getelementptr inbounds/s/%a,/%base,/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/getelementptr inbounds/getelementptr/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/store i8/store volatile i8/' %s | opt -passes=cj-array-fusion -S | FileCheck %s --check-prefix=KEEP
;
; FUSED-LABEL: @update_reduce(
; FUSED-NOT: update:
; FUSED: reduce:
; FUSED: store i8 %y
; FUSED-NEXT: %acc = add i8 %y, %sum
; KEEP-LABEL: @update_reduce(
; KEEP: update:
; KEEP: store
; KEEP: reduce:
; KEEP: %v = load i8

target datalayout = "e-p:64:64-p1:64:64:64:64"
declare void @poll()
declare void @escape(ptr addrspace(1))

; The vector reduction should consume the updated value without a second
; vector loop reading back the array.
; CHECK-LABEL: define i8 @update_reduce(
; CHECK: vector.body:
; CHECK: phi <{{[0-9]+}} x i8>
; CHECK: store <{{[0-9]+}} x i8>
; CHECK-NOT: vector.body{{[0-9]+}}:
; CHECK: @llvm.vector.reduce.add
; CHECK: ret i8
define i8 @update_reduce(ptr addrspace(1) noalias %a, ptr %initialptr) gc "cangjie" {
entry:
  ; OFFSET %base = getelementptr i8, ptr addrspace(1) %a, i64 9223372036854775800
  br label %update

update:
  %i = phi i64 [ 0, %entry ], [ %inc, %update ]
  %p = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %i
  %x = load i8, ptr addrspace(1) %p
  %y = mul i8 %x, 3
  store i8 %y, ptr addrspace(1) %p
  %inc = add nuw i64 %i, 1
  %end = icmp eq i64 %inc, 65536
  br i1 %end, label %between, label %update

between:
  ; LIVEOUT %last = phi i8 [ %y, %update ]
  ; ESCAPE call void @escape(ptr addrspace(1) %a)
  %initial = load i8, ptr %initialptr
  br label %reduce

reduce:
  %j = phi i64 [ 0, %between ], [ %next, %reduce ]
  %sum = phi i8 [ %initial, %between ], [ %acc, %reduce ]
  %q = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %j
  %v = load i8, ptr addrspace(1) %q
  ; POLL call void @poll()
  %acc = add i8 %v, %sum
  %next = add nuw i64 %j, 1
  %done = icmp eq i64 %next, 65536
  br i1 %done, label %exit, label %reduce

exit:
  ret i8 %acc
}
