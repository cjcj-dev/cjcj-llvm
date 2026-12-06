; RUN: opt --opaque-pointers -passes=cj-runtime-lowering -verify-each -S < %s | FileCheck %s --check-prefix=LOWER
; RUN: opt --opaque-pointers -passes='cj-runtime-lowering,licm' -S < %s | FileCheck %s --check-prefix=LICM
;
; The TypeInfo kind byte read by llvm.cj.is.reference is immutable runtime
; metadata, so its lowered load carries !invariant.load and LICM can hoist it
; past the in-loop store that may alias it.

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

declare i1 @llvm.cj.is.reference(ptr)

; LOWER-LABEL: @is_ref_loop(
; LOWER: load i8, ptr {{.*}}!invariant.load
; LOWER-NOT: call i1 @llvm.cj.is.reference

; LICM-LABEL: @is_ref_loop(
; LICM: entry:
; LICM: load i8, ptr {{.*}}!invariant.load
; LICM: loop:
; LICM-NOT: load i8
; LICM: exit:
define void @is_ref_loop(ptr %ti, ptr %out, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %r = call i1 @llvm.cj.is.reference(ptr %ti)
  %z = zext i1 %r to i8
  %slot = getelementptr inbounds i8, ptr %out, i64 %i
  store i8 %z, ptr %slot, align 1
  %i.next = add nuw nsw i64 %i, 1
  %c = icmp eq i64 %i.next, %n
  br i1 %c, label %exit, label %loop

exit:
  ret void
}
