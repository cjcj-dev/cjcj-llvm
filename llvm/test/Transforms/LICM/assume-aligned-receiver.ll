; RUN: opt -S -passes='loop-mssa(licm)' -verify-each %s | FileCheck %s
; Move the assumption to %read, where it no longer dominates the preheader.
; RUN: sed -e '/^  call void @llvm.assume/{h;d;}' -e '/^read:$/G' %s | opt -S -passes='loop-mssa(licm)' -verify-each | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/i64 24/i64 25/' %s | opt -S -passes='loop-mssa(licm)' | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/i64 24/i64 32/' %s | opt -S -passes='loop-mssa(licm)' | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/i64 24/i64 9223372036854775800/' %s | opt -S -passes='loop-mssa(licm)' | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/"align"(ptr addrspace(1) %receiver, i64 8)/"align"(ptr addrspace(1) %receiver, i64 4)/' %s | opt -S -passes='loop-mssa(licm)' | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; ESCAPE //g' %s | opt -S -passes='loop-mssa(licm)' | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; ALIAS //g' %s | opt -S -passes='loop-mssa(licm)' | FileCheck %s --check-prefix=KEEP

; RUN: sed -e 's/; WRAP //' -e '/^  %field =/s/%receiver/%high2/' %s | opt -S -passes='loop-mssa(licm)' | FileCheck %s --check-prefix=KEEP
; A frontend may know the receiver size before the class layout pass supplies
; the alignment. Conditional reads still need both facts at the preheader.
; CHECK-LABEL: define i64 @read_field(
; CHECK: entry:
; CHECK: %value = load i64
; CHECK: br label %loop
; KEEP-LABEL: define i64 @read_field(
; KEEP: entry:
; KEEP-NOT: load i64
; KEEP: read:
; KEEP: %value = load i64

declare void @llvm.assume(i1)
declare void @safepoint(ptr addrspace(1))

define i64 @read_field(ptr addrspace(1) dereferenceable(32) %receiver, i64 %n) gc "cangjie" {
entry:
  call void @llvm.assume(i1 true) [ "dereferenceable"(ptr addrspace(1) %receiver, i64 32), "align"(ptr addrspace(1) %receiver, i64 8) ]
  ; WRAP %high1 = getelementptr i8, ptr addrspace(1) %receiver, i64 9223372036854775800
  ; WRAP %high2 = getelementptr i8, ptr addrspace(1) %high1, i64 9223372036854775800
  %field = getelementptr i8, ptr addrspace(1) %receiver, i64 24
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %test = icmp ult i64 %i, %n
  ; ESCAPE call void @safepoint(ptr addrspace(1) %receiver)
  ; ALIAS store volatile i64 %i, ptr addrspace(1) %field, align 1
  br i1 %test, label %read, label %latch

read:
  %value = load i64, ptr addrspace(1) %field, align 8
  br label %latch

latch:
  %result = phi i64 [ %value, %read ], [ 0, %loop ]
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 16
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %result
}
