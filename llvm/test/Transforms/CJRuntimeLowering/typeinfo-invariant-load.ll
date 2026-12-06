; RUN: opt --opaque-pointers -passes=cj-runtime-lowering -verify-each -S < %s | FileCheck %s --check-prefix=LOWER
; RUN: opt --opaque-pointers -passes='cj-runtime-lowering,function(loop-mssa(licm))' -S < %s | FileCheck %s --check-prefix=LICM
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

declare i64 @llvm.cj.get.field.offset(ptr, i64, i32)
declare i1 @llvm.cj.is.typeinfo.equal(ptr, ptr)
declare ptr @llvm.cj.get.type.info(ptr, i32, ptr)

@RawArray.tt = external global i8

; Object path: the offsets table pointer and the per-field offset are both
; immutable TypeInfo data.
; LOWER-LABEL: @field_offset_object(
; LOWER: load ptr, ptr {{.*}}!invariant.load
; LOWER: load i32, ptr {{.*}}!invariant.load
; LOWER-NOT: call i64 @llvm.cj.get.field.offset
; LOWER: ret i64
define i64 @field_offset_object(ptr %ti, i64 %idx) {
entry:
  %off = call i64 @llvm.cj.get.field.offset(ptr %ti, i64 %idx, i32 8)
  ret i64 %off
}

; Array path (RawArray TypeInfo): element TypeInfo, its kind and its size.
; LOWER-LABEL: @field_offset_array(
; LOWER: load ptr, ptr {{.*}}!invariant.load
; LOWER: load i8, ptr {{.*}}!invariant.load
; LOWER: load i32, ptr {{.*}}!invariant.load
; LOWER-NOT: call i64 @llvm.cj.get.field.offset
; LOWER: ret i64
define i64 @field_offset_array(ptr %args, i64 %idx) {
entry:
  %ti = call ptr @llvm.cj.get.type.info(ptr @RawArray.tt, i32 1, ptr %args)
  %off = call i64 @llvm.cj.get.field.offset(ptr %ti, i64 %idx, i32 8)
  ret i64 %off
}

; is.typeinfo.equal compares the two immutable UUIDs.
; LOWER-LABEL: @typeinfo_equal(
; LOWER: load i32, ptr {{.*}}!invariant.load
; LOWER: load i32, ptr {{.*}}!invariant.load
; LOWER: icmp eq i32
; LOWER-NOT: call i1 @llvm.cj.is.typeinfo.equal
; LOWER: ret i1
define i1 @typeinfo_equal(ptr %a, ptr %b) {
entry:
  %eq = call i1 @llvm.cj.is.typeinfo.equal(ptr %a, ptr %b)
  ret i1 %eq
}
