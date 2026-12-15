; RUN: opt --cangjie-pipeline -passes=indvars -verify-each -S %s | FileCheck %s

declare void @throw_oob(i64, i64) noreturn

; 1. POSITIVE (SHA-256 _block shape): canonical IV 0..64 splits header on
;    i < 16 (checking i <u len) vs i >= 16 (checking (i+k)&15 <u len).
;    Reaching i >= 16 proves len >=u 16, so all masked checks fold to true
;    with zero loop cloning!
; CHECK-LABEL: @sha256_phase_dominated_checks(
; CHECK: phase1:
; CHECK: %ok1 = icmp ult i64 %i, %len
; CHECK: br i1 %ok1, label %phase1.body, label %throw1
; CHECK: phase2:
; CHECK-NOT: icmp ult i64 %idx1, %len
; CHECK-NOT: icmp ult i64 %idx2, %len
; CHECK: br i1 true, label %phase2.b1, label %throw2
; CHECK: phase2.b1:
; CHECK: br i1 true, label %phase2.body, label %throw3
define i64 @sha256_phase_dominated_checks(ptr %w, i64 %len) gc "cangjie" {
entry:
  br label %header

header:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %latch ]
  %is_p1 = icmp ult i64 %i, 16
  br i1 %is_p1, label %phase1, label %phase2

phase1:
  %ok1 = icmp ult i64 %i, %len
  br i1 %ok1, label %phase1.body, label %throw1

throw1:
  call void @throw_oob(i64 %i, i64 %len)
  unreachable

phase1.body:
  %p1 = getelementptr i64, ptr %w, i64 %i
  %v1 = load i64, ptr %p1, align 8
  br label %latch

phase2:
  %a1 = add nuw nsw i64 %i, 1
  %idx1 = and i64 %a1, 15
  %ok2 = icmp ult i64 %idx1, %len
  br i1 %ok2, label %phase2.b1, label %throw2

throw2:
  call void @throw_oob(i64 %idx1, i64 %len)
  unreachable

phase2.b1:
  %a2 = add nuw nsw i64 %i, 14
  %idx2 = and i64 %a2, 15
  %ok3 = icmp ult i64 %idx2, %len
  br i1 %ok3, label %phase2.body, label %throw3

throw3:
  call void @throw_oob(i64 %idx2, i64 %len)
  unreachable

phase2.body:
  %p2 = getelementptr i64, ptr %w, i64 %idx1
  %v2 = load i64, ptr %p2, align 8
  %p3 = getelementptr i64, ptr %w, i64 %idx2
  %v3 = load i64, ptr %p3, align 8
  %sum2 = add i64 %v2, %v3
  br label %latch

latch:
  %val = phi i64 [ %v1, %phase1.body ], [ %sum2, %phase2.body ]
  %acc.next = add i64 %acc, %val
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 64
  br i1 %done, label %exit, label %header

exit:
  ret i64 %acc.next
}

; 2. NEGATIVE: Mask 31 allows values up to 31 (>= 16), MUST KEEP bounds check!
; CHECK-LABEL: @negative_mask_exceeds_phase_threshold(
; CHECK: phase2:
; CHECK: %ok2 = icmp ult i64 %idx1, %len
; CHECK: br i1 %ok2, label %phase2.body, label %throw2
define i64 @negative_mask_exceeds_phase_threshold(ptr %w, i64 %len) gc "cangjie" {
entry:
  br label %header

header:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %latch ]
  %is_p1 = icmp ult i64 %i, 16
  br i1 %is_p1, label %phase1, label %phase2

phase1:
  %ok1 = icmp ult i64 %i, %len
  br i1 %ok1, label %phase1.body, label %throw1

throw1:
  call void @throw_oob(i64 %i, i64 %len)
  unreachable

phase1.body:
  %p1 = getelementptr i64, ptr %w, i64 %i
  %v1 = load i64, ptr %p1, align 8
  br label %latch

phase2:
  %a1 = add nuw nsw i64 %i, 1
  %idx1 = and i64 %a1, 31
  %ok2 = icmp ult i64 %idx1, %len
  br i1 %ok2, label %phase2.body, label %throw2

throw2:
  call void @throw_oob(i64 %idx1, i64 %len)
  unreachable

phase2.body:
  %p2 = getelementptr i64, ptr %w, i64 %idx1
  %v2 = load i64, ptr %p2, align 8
  br label %latch

latch:
  %val = phi i64 [ %v1, %phase1.body ], [ %v2, %phase2.body ]
  %acc.next = add i64 %acc, %val
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 64
  br i1 %done, label %exit, label %header

exit:
  ret i64 %acc.next
}

; 3. NEGATIVE: Phase 2 checks a DIFFERENT array length (%len2 != %len), MUST KEEP!
; CHECK-LABEL: @negative_different_length(
; CHECK: phase2:
; CHECK: %ok2 = icmp ult i64 %idx1, %len2
; CHECK: br i1 %ok2, label %phase2.body, label %throw2
define i64 @negative_different_length(ptr %w, i64 %len, i64 %len2) gc "cangjie" {
entry:
  br label %header

header:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %latch ]
  %is_p1 = icmp ult i64 %i, 16
  br i1 %is_p1, label %phase1, label %phase2

phase1:
  %ok1 = icmp ult i64 %i, %len
  br i1 %ok1, label %phase1.body, label %throw1

throw1:
  call void @throw_oob(i64 %i, i64 %len)
  unreachable

phase1.body:
  %p1 = getelementptr i64, ptr %w, i64 %i
  %v1 = load i64, ptr %p1, align 8
  br label %latch

phase2:
  %a1 = add nuw nsw i64 %i, 1
  %idx1 = and i64 %a1, 15
  %ok2 = icmp ult i64 %idx1, %len2
  br i1 %ok2, label %phase2.body, label %throw2

throw2:
  call void @throw_oob(i64 %idx1, i64 %len2)
  unreachable

phase2.body:
  %p2 = getelementptr i64, ptr %w, i64 %idx1
  %v2 = load i64, ptr %p2, align 8
  br label %latch

latch:
  %val = phi i64 [ %v1, %phase1.body ], [ %v2, %phase2.body ]
  %acc.next = add i64 %acc, %val
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 64
  br i1 %done, label %exit, label %header

exit:
  ret i64 %acc.next
}

; 4. NEGATIVE: Non-unit step (+2) skips i = 15, so len could be 15; MUST KEEP!
; CHECK-LABEL: @negative_step_two(
; CHECK: phase2:
; CHECK: %ok2 = icmp ult i64 %idx1, %len
; CHECK: br i1 %ok2, label %phase2.body, label %throw2
define i64 @negative_step_two(ptr %w, i64 %len) gc "cangjie" {
entry:
  br label %header

header:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %latch ]
  %is_p1 = icmp ult i64 %i, 16
  br i1 %is_p1, label %phase1, label %phase2

phase1:
  %ok1 = icmp ult i64 %i, %len
  br i1 %ok1, label %phase1.body, label %throw1

throw1:
  call void @throw_oob(i64 %i, i64 %len)
  unreachable

phase1.body:
  %p1 = getelementptr i64, ptr %w, i64 %i
  %v1 = load i64, ptr %p1, align 8
  br label %latch

phase2:
  %a1 = add nuw nsw i64 %i, 1
  %idx1 = and i64 %a1, 15
  %ok2 = icmp ult i64 %idx1, %len
  br i1 %ok2, label %phase2.body, label %throw2

throw2:
  call void @throw_oob(i64 %idx1, i64 %len)
  unreachable

phase2.body:
  %p2 = getelementptr i64, ptr %w, i64 %idx1
  %v2 = load i64, ptr %p2, align 8
  br label %latch

latch:
  %val = phi i64 [ %v1, %phase1.body ], [ %v2, %phase2.body ]
  %acc.next = add i64 %acc, %val
  %i.next = add nuw nsw i64 %i, 2
  %done = icmp eq i64 %i.next, 64
  br i1 %done, label %exit, label %header

exit:
  ret i64 %acc.next
}

; 5. POSITIVE (fasta generateRandom --int-overflow wrapping): plain mul/add
;    modular LCG recurrence (x * 3877 + 29573) % 139968 interleaved 4-way.
; CHECK-LABEL: @interleave_wrapping_lcg(
; CHECK: %mod.iv = phi i32
; CHECK: %mod.iv1 = phi i32
; CHECK: %mod.iv2 = phi i32
; CHECK: %mod.iv3 = phi i32
define i32 @interleave_wrapping_lcg(ptr %buf, i64 %n, i32 %seed) gc "cangjie" {
entry:
  %pos = icmp sgt i64 %n, 0
  br i1 %pos, label %preheader, label %ret0

preheader:
  br label %loop

loop:
  %i = phi i64 [ 0, %preheader ], [ %i.next, %loop ]
  %s = phi i32 [ %seed, %preheader ], [ %s.next, %loop ]
  %mul = mul i32 %s, 3877
  %add = add i32 %mul, 29573
  %s.next = urem i32 %add, 139968
  %gep = getelementptr i32, ptr %buf, i64 %i
  store i32 %s.next, ptr %gep, align 4
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i32 %s.next

ret0:
  ret i32 %seed
}
