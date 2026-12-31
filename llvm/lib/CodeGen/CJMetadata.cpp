//===- CJMetadata.cpp - Self-Defined CJMetadata Section ----------*- C++-*-===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2025. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This file generates cangjie self-defined CJMetadata section.
//
//===----------------------------------------------------------------------===//
#include "llvm/CodeGen/CJMetadata.h"

#include "llvm/BinaryFormat/COFF.h"
#include "llvm/BinaryFormat/ELF.h"
#include "llvm/CodeGen/AsmPrinter.h"
#include "llvm/CodeGen/CangjieRuntimeLayout.h"
#include "llvm/CodeGen/GCMetadata.h"
#include "llvm/CodeGen/StackMaps.h"
#include "llvm/IR/Comdat.h"
#include "llvm/IR/DebugInfoMetadata.h"
#include "llvm/IR/GlobalValue.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/Statepoint.h"
#include "llvm/MC/MCAsmInfo.h"
#include "llvm/MC/MCContext.h"
#include "llvm/MC/MCObjectFileInfo.h"
#include "llvm/MC/MCSectionCOFF.h"
#include "llvm/MC/MCSectionELF.h"
#include "llvm/MC/MCSectionMachO.h"
#include "llvm/MC/MCStreamer.h"
#include "llvm/MC/MCSymbolELF.h"
#include "llvm/Target/TargetMachine.h"

#include <cmath>
#include <set>

namespace llvm {
// The runtime walks through frames without the return-poll descriptor bit
// before publishing its next stack watermark (zStackWatermark.cpp:104-126).
// Restrict elision to rewritten leaves: the only calls admitted are the
// compiler's own polls, with no live roots or aggregate stack-map bundles.
static bool isRootlessCJLeaf(const Function &F) {
  if (!F.getParent()->getModuleFlag("HasRewrittenStatepoint") ||
      F.isDeclaration() || F.isVarArg())
    return false;
  Type *Ret = F.getReturnType();
  if (!Ret->isVoidTy() && !Ret->isIntegerTy() && !Ret->isFloatingPointTy())
    return false;
  for (const Instruction &I : instructions(F)) {
    if (isa<AllocaInst>(I))
      return false;
    auto *Call = dyn_cast<CallBase>(&I);
    if (!Call || isa<DbgInfoIntrinsic>(Call))
      continue;
    auto *SP = dyn_cast<GCStatepointInst>(Call);
    if (!SP || SP->getNumOperandBundles() || !SP->getActualCalledFunction())
      return false;
    StringRef Name = SP->getActualCalledFunction()->getName();
    if (Name != "CJ_MCC_StackCheck" && Name != "CJ_MCC_HandleSafepoint")
      return false;
  }
  return true;
}

bool needsCJReturnPoll(const Function &F, const Triple &TT) {
  return (TT.isOSLinux() || TT.isOSDarwin() ||
          (TT.isOSWindows() && TT.getArch() == Triple::x86_64)) &&
         F.hasCangjieGC() &&
         !F.hasFnAttribute("gc-leaf-function") &&
         !F.hasFnAttribute("cj_fast_call") &&
         !F.hasFnAttribute(Attribute::Naked) &&
         !(TT.getArch() == Triple::x86_64 && TT.isOSLinux() &&
           isRootlessCJLeaf(F));
}

cl::opt<bool> CJLegacyFuncMap(
    "cj-legacy-funcmap", cl::Hidden, cl::init(false),
    cl::desc("Emit legacy 16-byte V2 cjfuncmap instead of compact 8-byte "
             "zero-relocation V3 cjfuncmap3"));

static cl::opt<bool> NoStackTraceInfo("no-stacktrace-info", cl::init(false),
                                      cl::NotHidden,
                                      cl::desc("disable cj stack trace info"));
enum class StackTraceFormat { Simple, Default, All };
static cl::opt<StackTraceFormat> StackTraceFormatFlag(
    "stack-trace-format", cl::init(StackTraceFormat::Default), cl::NotHidden,
    cl::desc("The format of cj stack trace"),
    cl::values(clEnumValN(StackTraceFormat::Simple, "simple",
                          "with only filename and linenumber"),
               clEnumValN(StackTraceFormat::Default, "default",
                          "without generic info"),
               clEnumValN(StackTraceFormat::All, "all", "with all info")));

cl::opt<bool> DisableGCSupport("disable-cangjie-gc", cl::init(false), cl::Hidden);
cl::opt<bool> EnableBarrierOnly("enable-cangjie-barrier-only", cl::init(false), cl::Hidden);
cl::opt<bool> EnableSafepointOnly("enable-cangjie-safepoint-only", cl::init(false), cl::Hidden);
cl::opt<bool> EnableStackGrow(
    "cj-stack-grow", cl::init(true), cl::Hidden,
    cl::desc("Enable Cangjie stack growth (default: true)"));
cl::opt<bool> CangjieJIT("cangjie-jit", cl::init(false), cl::Hidden);
// Spelled as in the LLVM 15 Cangjie fork; cjc passes --cj-safepoint-outline=false
// to llc at -O2.
cl::opt<bool> EnableSafepointOutline("cj-safepoint-outline", cl::init(false),
                                     cl::Hidden);
cl::opt<unsigned> CangjieStackCheckSize("cangjie-stack-check-size", cl::init(4096), cl::Hidden);

// StrPoolDictSplitSize is defined through elapsed time test on dict loading
// and string decoding. The maximum size of 5000 can keep the elapsed time below
// 1 millisecond, which is a desired cost. When the string pool dict size
// is between 1000 and 5000, the split size will be correspondingly calculated
// by function getStrPoolDictSplitSize().
static uint32_t StrPoolDictSplitMaxSize = 5000;
static uint32_t StrPoolDictSplitMinSize = 1000;

namespace {
const std::string StrPool(".Lstr_pool.");
const std::string StrPoolDict(".Lstr_pool_dict.");
} // namespace
CJMetadataInfo::CJMetadataInfo(AsmPrinter &AP, StackMaps &SM)
    : AP(AP), SM(SM), OS(*AP.OutStreamer), Context(AP.OutContext),
      TT(AP.TM.getTargetTriple()) {}

void processAggregateTypeOffsets(Type *Ty, SmallVectorImpl<uint64_t> &Refs,
                                 const DataLayout &DL, const GCStrategy *GS,
                                 uint64_t BaseOff) {
  if (auto *PT = dyn_cast<PointerType>(Ty)) {
    if (*GS->isGCManagedPointer(PT)) {
      unsigned PtrSize = DL.getPointerSize();
      if (BaseOff % PtrSize != 0)
        report_fatal_error(
            "Cangjie GC global root offset must be pointer-size aligned");
      Refs.push_back(BaseOff);
    }
    return;
  }

  if (auto *ST = dyn_cast<StructType>(Ty)) {
    const StructLayout *SL = DL.getStructLayout(ST);
    for (uint32_t I = 0; I < ST->getNumElements(); ++I)
      processAggregateTypeOffsets(ST->getElementType(I), Refs, DL, GS,
                                  BaseOff + SL->getElementOffset(I));
    return;
  }

  if (auto *AT = dyn_cast<ArrayType>(Ty)) {
    Type *ElementType = AT->getElementType();
    uint64_t ElementSize = DL.getTypeAllocSize(ElementType).getFixedValue();
    for (uint64_t I = 0; I < AT->getNumElements(); ++I)
      processAggregateTypeOffsets(ElementType, Refs, DL, GS,
                                  BaseOff + I * ElementSize);
    return;
  }

  if (auto *VT = dyn_cast<VectorType>(Ty)) {
    Type *ElementType = VT->getElementType();
    if (auto *PT = dyn_cast<PointerType>(ElementType)) {
      if (*GS->isGCManagedPointer(PT)) {
        auto *FVT = dyn_cast<FixedVectorType>(VT);
        if (!FVT)
          report_fatal_error(
              "Scalable vector of GC pointers is unsupported in Cangjie GC "
              "global roots");
        unsigned PtrSize = DL.getPointerSize();
        uint64_t ElementSize = DL.getTypeAllocSize(ElementType).getFixedValue();
        for (unsigned I = 0, E = FVT->getNumElements(); I < E; ++I) {
          uint64_t Off = BaseOff + I * ElementSize;
          if (Off % PtrSize != 0)
            report_fatal_error(
                "Cangjie GC global root offset must be pointer-size aligned");
          Refs.push_back(Off);
        }
      }
    }
  }
}

void CJMetadataInfo::init() {
  const MCObjectFileInfo *MOFI = Context.getObjectFileInfo();
  TD[SDKVersionIdx].TableSection = MOFI->getCJSDKVersionSection();
  TD[MethodInfoTableIdx].TableSection = MOFI->getCJMethodInfoSection();
  TD[GlobalInitFuncIdx].TableSection = MOFI->getCJGlobalInitFuncSection();
  TD[StringPoolDictTableIdx].TableSection = MOFI->getCJStringPoolDictSection();
  TD[StringPoolTableIdx].TableSection = MOFI->getCJStringPoolSection();
  TD[StackMapTableIdx].TableSection = MOFI->getCJStackMapSection();
  TD[GCTibTableIdx].TableSection = MOFI->getCJGCTibSection();
  TD[GCRootsTableIdx].TableSection = MOFI->getCJGCRootSection();
  TD[TypeInfoTableIdx].TableSection = MOFI->getTypeInfoSection();
  TD[TypeTemplateIdx].TableSection = MOFI->getCJTypeTemplateSection();
  TD[TypeFieldsIdx].TableSection = MOFI->getCJTypeFieldsSection();
  TD[TypeExtTableIdx].TableSection = MOFI->getTypeExtSection();
  TD[MTableIdx].TableSection = MOFI->getCJMtableSection();
  TD[StaticGIIdx].TableSection = MOFI->getCJStaticGenericTISection();
  TD[GCFlagsIdx].TableSection = MOFI->getCJGCFlagsSection();
  TD[ReflectPkgInfoIdx].TableSection = MOFI->getCJReflectPkgInfoSection();
  TD[ReflectGVInfoIdx].TableSection = MOFI->getCJReflectGVSection();
  TD[ReflectGIIdx].TableSection = MOFI->getCJReflectGenericTISection();
  TD[InnerTypeExtensionsIdx].TableSection =
      MOFI->getCJInnerTypeExtensionsSection();
  TD[OuterTypeExtensionsIdx].TableSection =
      MOFI->getCJOuterTypeExtensionsSection();
  String2Symbol.clear();
  SplitedMangledStr.Items.clear();
  StrPoolDictOffsetsSym = Context.getOrCreateSymbol(".Lstr_pool_dict_offsets");
  StrPoolIdx = 0;
  NextUniqueSecID = 1;
  FuncPtrSize = (SM.isARM() || AP.TM.getTargetTriple().isArch32Bit()) ? 4 : 8; // method pc size, arm: 4 byte, other: 8 byte
}

void CJMetadataInfo::recordKlass(const GlobalVariable *GV) {
  if (!GV->hasInitializer()) {
    ExternalTITable.push_back(GV); // external , undef classmeta
    return;
  }
  InternalTITable.push_back(GV);
}

void CJMetadataInfo::recordGlobalVariable(const GlobalVariable *GV) {
  if (!GV->isCJMeta())
    return;

  auto HandleGVAttribute = [this](const GlobalVariable *GV) -> void {
    if (GV->isCJReflectPkgInfo()) {
      ReflectPkgInfoGV.push_back(GV);
      return;
    }

    if (GV->isCJReflectStr()) {
      ReflectStrGV.push_back(GV);
      return;
    }

    if (GV->hasAttribute("CFileReflect")) {
      ReflectOtherGV.push_back(GV);
      return;
    }

    if (GV->isCJTypeTemplate()) {
      TypeTemplateGVTable.push_back(GV);
      return;
    }

    if (GV->isCJReflectGeneticTI()) {
      ReflectGeneticTI.push_back(GV);
      return;
    }

    if (GV->isCJTypeInfo()) {
      recordKlass(GV);
      return;
    }

    if (GV->isCJTypeName() || GV->isCJTIOffsets() || GV->isCJTITypeArgs() ||
        GV->isCJTIFields() || GV->isCJTTFieldsFns() ||
        GV->isCJReflectUpperBounds() || GV->isCJFunctableTable()) {
      TIFieldsTable.push_back(GV);
      return;
    }

    if (GV->isCJMTable()) {
      MTableTable.push_back(GV);
      return;
    }

    if (GV->isCJTypeExt()) {
      TypeExtTable.push_back(GV);
      return;
    }

    if (GV->isCJGCTib()) {
      GCTibTable.push_back(GV);
      return;
    }

    if (GV->isCJStaticGenericTI()) {
      assert(GV->hasInitializer() && "StaticGenericTI has no Initializer!");
      const Constant *C = GV->getInitializer();
      for (unsigned Idx = 0; Idx < C->getNumOperands(); Idx++) {
        Value *Op = C->getOperand(Idx)->stripPointerCasts();
        if (auto *RefGV = dyn_cast<GlobalValue>(Op)) {
          if (RefGV->hasExternalLinkage() || RefGV->isDeclarationForLinker())
            continue;
          StaticGenericTI.push_back(RefGV);
        }
      }
      return;
    }

    if (GV->isCJInnerTypeExtensions()) {
      assert(GV->hasInitializer());
      InnerTypeExtensions.push_back(GV);
      return;
    }

    if (GV->isCJOuterTypeExtensions()) {
      assert(GV->hasInitializer());
      auto *C = GV->getInitializer();
      for (unsigned I = 0; I < C->getNumOperands(); ++I)
        OuterTypeExtensions.push_back(cast<GlobalVariable>(C->getOperand(I)));
      return;
    }
  };

  HandleGVAttribute(GV);

  if (!GV->hasExactDefinition() && AP.TM.getRelocationModel() == Reloc::PIC_ &&
      !GV->hasWeakODRLinkage())
    return;

  // Func can have different GC Strategy, but GV has only one GC Strategy.
  GCStrategy *GS = AP.getAnalysisIfAvailable<GCModuleInfo>()->getGCStrategy(
      StringRef("cangjie"));

  // Immutable literal records contain plain linker addresses. They are read
  // in the compiler's plain domain and must not enter the colored root table.
  // Keep the metadata handled above; only GC root registration is excluded.
  if (GV->isConstant() && !GV->isExternallyInitialized())
    return;

  // GCRoots
  if (auto PT = dyn_cast<PointerType>(GV->getValueType())) {
    if (*GS->isGCManagedPointer(PT)) {
      GCRootTable.push_back(getGVRefSymbol(GV));
    }
  }

  // also stack map use.
  if (GV->getValueType()->isAggregateType() ||
      GV->getValueType()->isVectorTy()) {
    // 8: Initial size of RefOffsets.
    SmallVector<uint64_t, 8> RefOffsets;
    processAggregateTypeOffsets(GV->getValueType(), RefOffsets,
                                GV->getParent()->getDataLayout(), GS, 0);
    if (RefOffsets.size() == 0)
      return;

    const MCExpr *GVRef = getGVRefSymbol(GV);
    for (const auto Off : RefOffsets) {
      const MCExpr *GVOff = MCBinaryExpr::createAdd(
          GVRef, MCConstantExpr::create(Off, Context), Context);
      GCRootTable.push_back(GVOff);
    }
  }
}

void CJMetadataInfo::recordMetadata() {
  for (const auto &G : M->globals())
    recordGlobalVariable(&G);

  recordExternalMethod();
}

void CJMetadataInfo::recordExternalMethod() {
  for (const auto &F : M->functions())
    if (F.isDeclaration() && F.hasCangjieGC())
      ExternalMethod.push_back(&F);
}

void CJMetadataInfo::recordCurrentFunc() {
  const Function &F = AP.MF->getFunction();
  if (!F.hasCangjieGC())
    return;

  // The runtime drops every function whose descriptor has a zero size. Both
  // labels exist once the body has been emitted, so a missing one means that
  // the target's AsmPrinter calls this too early.
  if (!AP.getFunctionBegin() || !AP.getFunctionEnd())
    report_fatal_error("Cangjie metadata for function '" + F.getName() +
                       "' recorded without its begin and end labels");

  FuncFlags[AP.CurrentFnSym] = AP.MF->getCJFuncMetaFlags();

  // Match AsmPrinter::emitCJMetadataInfo: only the Cangjie format needs
  // function-only records. Even without callsites it needs the actual frame.
  // Record it while the MachineFunction is still available.
  StackMaps::CallsiteInfo CSInfo;
  SM.updateOrInsertFnInfo(AP.CurrentFnSym, CSInfo);

  // pc + methodinfo. stackmap symbol
  if (F.hasComdat()) {
    ComdatMethodTable.push_back(
        std::make_tuple(AP.CurrentFnSym, AP.getFunctionBegin(),
                        AP.getFunctionEnd(), AP.MF->getFunctionNumber(), &F));
  } else if (F.hasFnAttribute("cjinit")) {
    InitMethodTable.push_back(
        std::make_tuple(AP.CurrentFnSym, AP.getFunctionBegin(),
                        AP.getFunctionEnd(), AP.MF->getFunctionNumber(), &F));
  } else {
    MethodTable.push_back(
        std::make_tuple(AP.CurrentFnSym, AP.getFunctionBegin(),
                        AP.getFunctionEnd(), AP.MF->getFunctionNumber(), &F));
  }
}

const MCExpr *CJMetadataInfo::getGVRefSymbol(const GlobalValue *GV) {
  if (isa<GlobalAlias>(GV)) {
    // Directly use the alias symbol itself
    MCSymbol *GASymbol = AP.TM.getSymbol(GV);
    return MCSymbolRefExpr::create(GASymbol, Context);
  }
  MCSymbol *GVSymbol = AP.TM.getSymbol(GV);
  if (GV->hasExactDefinition()) {
    MCSymbol *RefSym =
        Context.getOrCreateSymbol(Twine(".LRef.") + GVSymbol->getName());
    return MCSymbolRefExpr::create(RefSym, Context);
  }
  return MCSymbolRefExpr::create(GVSymbol, Context);
}

const MCExpr *CJMetadataInfo::getOrInsertStrPoolOffset(std::string &Str,
                                                       const MCSymbol *DescSym,
                                                       bool MachONeedNoOffset) {
  auto Itr = String2Symbol.find(Str);
  MCSymbol *StrPoolSym = nullptr;
  if (Itr == String2Symbol.end()) {
    StrPoolSym =
        Context.getOrCreateSymbol(StrPool + std::to_string(StrPoolIdx++));
    String2Symbol[Str] = StrPoolSym;
  } else {
    StrPoolSym = Itr->second;
  }
  assert(StrPoolSym && ".Lstr_pool symbol should not be null");
  if (MachONeedNoOffset) {
    return MCSymbolRefExpr::create(StrPoolSym, Context);
  }
  return MCBinaryExpr::createSub(MCSymbolRefExpr::create(StrPoolSym, Context),
                                 MCSymbolRefExpr::create(DescSym, Context),
                                 Context);
}

uint64_t CJMetadataInfo::addMangledStr(std::string &Str) {
  return SplitedMangledStr.getOrInsertIndex(Str) + 1;
}

bool isCurrentCharDigit(char C) { return C >= '0' && C <= '9'; }

void CJMetadataInfo::splitStr(std::string &Str,
                              std::vector<uint64_t> &CompressedCode) {
  if (Str.empty())
    return;

  uint32_t CurIdx = 0;
  uint32_t StrLen = Str.length();
  std::string TmpStr;
  while (CurIdx < StrLen) {
    if (!isCurrentCharDigit(Str[CurIdx])) {
      TmpStr += Str[CurIdx];
      CurIdx++;
      continue;
    }
    if (!TmpStr.empty()) {
      CompressedCode.push_back(addMangledStr(TmpStr));
      TmpStr.clear();
    }
    bool NeedNestedSplit = false;
    if (Str[CurIdx] == '0') {
      NeedNestedSplit = true;
    }
    std::string NumStr;
    while (CurIdx < StrLen && isCurrentCharDigit(Str[CurIdx])) {
      NumStr += Str[CurIdx];
      ++CurIdx;
    }
    // A digit run that does not fit in 32 bits cannot be a length prefix.
    uint32_t IdentifyLen = 0;
    if (StringRef(NumStr).getAsInteger(10, IdentifyLen) || IdentifyLen == 0 ||
        IdentifyLen > StrLen - CurIdx) {
      CompressedCode.push_back(addMangledStr(NumStr));
      continue;
    }
    TmpStr = Str.substr(CurIdx, IdentifyLen);
    CurIdx += IdentifyLen;
    for (uint32_t i = 0; i < TmpStr.size(); i++) {
      if (isCurrentCharDigit(TmpStr[i])) {
        NeedNestedSplit = true;
        break;
      }
    }
    if (NeedNestedSplit) {
      CompressedCode.push_back(addMangledStr(NumStr));
      splitStr(TmpStr, CompressedCode);
    } else {
      auto Comb = NumStr + TmpStr;
      CompressedCode.push_back(addMangledStr(Comb));
    }
    TmpStr.clear();
    continue;
  }
  if (!TmpStr.empty()) {
    CompressedCode.push_back(addMangledStr(TmpStr));
  }
}

// ULEB: The highest bit of each byte is used to indicate whether the encoding
// is complete, and the remaining 7 bits are used to represent the integer
// value.
void ulebEncodeSignleStr(uint64_t Val, std::string &Result) {
  do {
    uint8_t Byte = Val & 0x7f;
    Val >>= 7;
    if (Val != 0) {
      Byte |= 0x80;
    }
    Result.push_back(Byte);
  } while (Val != 0);
}

std::string ulebEncode(std::vector<std::uint64_t> &Strs) {
  std::string StrCode;
  for (auto StrIndex : Strs) {
    ulebEncodeSignleStr(StrIndex, StrCode);
  }
  return StrCode;
}

void CJMetadataInfo::emitStackTraceInfo(const Function *Func,
                                        const MCSymbol *FuncSym,
                                        const MCSymbol *DescSym) {
  unsigned StrSize = 4; // string offset size, 4 bytes
  if (NoStackTraceInfo || !Func) {
    OS.emitIntValue(0, StrSize);
    OS.emitIntValue(0, StrSize);
    OS.emitIntValue(0, StrSize);
    OS.emitIntValue(0, StrSize);
    return;
  }

  // set default value "" for  dir and fileName
  std::string DirStr("");
  std::string FileNameStr("");
  std::string MethodNameStr("");
  if (!Func->hasFnAttribute("cj_stack_trace_omit")) {
    MethodNameStr = FuncSym->getName().str();
    DISubprogram *SP = Func->getSubprogram();
    if (SP != nullptr) {
      DIFile *File = SP->getFile();
      if (File != nullptr) {
        DirStr = File->getDirectory().str();
        FileNameStr = File->getFilename().str();
      }
    }
  }
  if (StackTraceFormatFlag == StackTraceFormat::Simple)
    MethodNameStr = "";
  std::vector<uint64_t> MethodCompressedCode;
  splitStr(MethodNameStr, MethodCompressedCode);
  std::string MethodNameStrIndex = ulebEncode(MethodCompressedCode);

  std::vector<uint64_t> DirCompressedCode;
  splitStr(DirStr, DirCompressedCode);
  std::string DirStrIndex = ulebEncode(DirCompressedCode);

  std::vector<uint64_t> FileCompressedCode;
  splitStr(FileNameStr, FileCompressedCode);
  std::string FileNameStrIndex = ulebEncode(FileCompressedCode);

  OS.emitValue(getOrInsertStrPoolOffset(MethodNameStrIndex, DescSym), StrSize);
  OS.emitValue(getOrInsertStrPoolOffset(DirStrIndex, DescSym), StrSize);
  OS.emitValue(getOrInsertStrPoolOffset(FileNameStrIndex, DescSym), StrSize);

  if (MethodCompressedCode.empty() && DirCompressedCode.empty() &&
      FileCompressedCode.empty()) {
    OS.emitIntValue(0, 4);
  } else {
    OS.emitValue(
        MCBinaryExpr::createSub(
            MCSymbolRefExpr::create(StrPoolDictOffsetsSym, AP.OutContext),
            MCSymbolRefExpr::create(DescSym, AP.OutContext), AP.OutContext),
        4);
  }
  return;
}

void CJMetadataInfo::emitEHTableOffset(unsigned FuncNumber) {
  MCSymbol *CurPCSymbol = Context.createTempSymbol();
  OS.emitLabel(CurPCSymbol);
  MCSymbol *EHTableSymbol =
      Context.lookupSymbol(Twine("CJ_except_table") + Twine(FuncNumber));
  if (EHTableSymbol != nullptr) {
    if (IsMachO) {
      const MCExpr *EHTableAddr =
          MCSymbolRefExpr::create(EHTableSymbol, Context);
      // 8: ehtable addr size, 8 bytes
      OS.emitValue(EHTableAddr, 8);
    } else {
      const MCExpr *EHTableOffset = MCBinaryExpr::createSub(
          MCSymbolRefExpr::create(EHTableSymbol, Context),
          MCSymbolRefExpr::create(CurPCSymbol, Context), Context);
      // 4: ehtable offset size, 4 bytes
      OS.emitValue(EHTableOffset, 4);
    }
  } else {
    // MachO is 8 bytes, others are 4 bytes
    IsMachO ? OS.emitIntValue(0, 8) : OS.emitIntValue(0, 4);
  }
}

MCSymbol *
AsmPrinter::getCJMachOMethodDescriptor(const MCSymbol &FuncName) const {
  return OutContext.getOrCreateSymbol("___cj_method_desc." + FuncName.getName());
}

MCSymbol *createCJMachOLocalAtom(MCStreamer &OS) {
  MCContext &Ctx = OS.getContext();
  // When reassembling arm64 text, MCMachOStreamer generates ltmpN labels
  // at section starts. Keep our explicit labels out of that namespace.
  if (!CJLegacyFuncMap && OS.hasRawTextSupport() &&
      Ctx.getTargetTriple().isAArch64())
    return Ctx.createLinkerPrivateSymbol("cj_atom");
  return Ctx.createLinkerPrivateTempSymbol();
}

// Match the linkage of both metadata atoms to the function. __cjmethodinfo
// has no_dead_strip, so coalescing just the map would retain duplicate
// descriptors even in a dead-stripped image.
static void setMachOMethodLinkage(MCStreamer &OS, MCSymbol *Label,
                                  const Function &F) {
  OS.emitSymbolAttribute(Label, MCSA_PrivateExtern);
  if (F.isWeakForLinker())
    OS.emitSymbolAttribute(Label, MCSA_WeakDefinition);
}

void CJMetadataInfo::emitDatas(const Function *F, const MCSymbol *FuncName,
                               const MCSymbol *FuncBegin,
                               const MCSymbol *FuncEnd, unsigned FuncNumber,
                               StringRef ComdatGroup) {
  StringRef Name = FuncName->getName();
  MCSymbol *DescSymbol;
  if (IsMachO) {
    if (!M->getModuleFlag("Cangjie_PACKAGE_ID"))
      report_fatal_error("There is not cangjie package id in module!");
    DescSymbol = AP.getCJMachOMethodDescriptor(*FuncName);
  } else {
    DescSymbol = Context.getOrCreateSymbol(".Lmethod_desc." + Name);
  }
  const bool NamedAtoms = IsMachO && F && !F->hasLocalLinkage();

  MCSection *FunctionMapSection = nullptr;
  if (IsMachO) {
    FunctionMapSection = Context.getMachOSection(
        CJLegacyFuncMap ? "__CJ_METADATA" : "__DATA_CONST",
        CJLegacyFuncMap ? "__cjfuncmap" : "__cjfuncmap3",
        MachO::S_ATTR_LIVE_SUPPORT, SectionKind::getReadOnly());
  } else if (TT.isOSBinFormatELF()) {
    unsigned Flags = ELF::SHF_ALLOC;
    const MCSymbolELF *LinkedToSym = nullptr;
    if (CJLegacyFuncMap) {
      Flags |= ELF::SHF_WRITE | ELF::SHF_GNU_RETAIN;
    } else {
      if (!ComdatGroup.empty())
        Flags |= ELF::SHF_GROUP;
      // Associate each compact V3 entry with its owning function section so
      // --gc-sections retains entries only for live functions and reclaims
      // dead functions together with their descriptors and stack maps.
      // Link to FuncName (CurrentFnSym) rather than FuncBegin: with direct
      // object emission, temporary labels such as .Lfunc_beginN can be unnamed
      // and violate MCContext::getELFSection's non-empty LinkedToSym contract.
      if (FuncName && !FuncName->getName().empty() &&
          (Context.getAsmInfo().useIntegratedAssembler() ||
           Context.getAsmInfo().binutilsIsAtLeast(2, 36))) {
        Flags |= ELF::SHF_LINK_ORDER;
        LinkedToSym = static_cast<const MCSymbolELF *>(FuncName);
      } else {
        Flags |= ELF::SHF_GNU_RETAIN;
      }
    }
    FunctionMapSection = Context.getELFSection(
        CJLegacyFuncMap ? "cjmeta_funcmap" : "cjmeta_funcmap3",
        ELF::SHT_PROGBITS, Flags, 0, ComdatGroup, !ComdatGroup.empty(),
        NextUniqueSecID++, LinkedToSym);
  } else if (TT.isOSBinFormatCOFF()) {
    StringRef Section = CJLegacyFuncMap ? ".cjfuncmap$m" : ".cjfuncmap3$m";
    unsigned Flags =
        COFF::IMAGE_SCN_CNT_INITIALIZED_DATA | COFF::IMAGE_SCN_MEM_READ;
    if (CJLegacyFuncMap)
      Flags |= COFF::IMAGE_SCN_MEM_WRITE;
    else if (!ComdatGroup.empty())
      // Associative selection alone does not mark the section as COMDAT.
      Flags |= COFF::IMAGE_SCN_LNK_COMDAT;
    if (ComdatGroup.empty())
      FunctionMapSection = Context.getCOFFSection(Section, Flags);
    else
      FunctionMapSection = Context.getCOFFSection(
          Section, Flags, Name, COFF::IMAGE_COMDAT_SELECT_ASSOCIATIVE);
  }
  if (FunctionMapSection && FuncBegin) {
    OS.pushSection();
    OS.switchSection(FunctionMapSection);
    OS.emitValueToAlignment(Align(CJLegacyFuncMap ? FuncPtrSize : 8));
    MCSymbol *EntrySym = nullptr;
    if (NamedAtoms) {
      EntrySym = Context.getOrCreateSymbol("___cj_funcmap." + Name);
      setMachOMethodLinkage(OS, EntrySym, *F);
    } else if (IsMachO) {
      EntrySym = createCJMachOLocalAtom(OS);
    } else if (!CJLegacyFuncMap) {
      EntrySym = Context.createTempSymbol();
    }
    if (EntrySym)
      OS.emitLabel(EntrySym);

    if (CJLegacyFuncMap) {
      OS.emitSymbolValue(FuncBegin, FuncPtrSize);
      OS.emitSymbolValue(DescSymbol, FuncPtrSize);
    } else {
      // Both signed offsets use the entry start, including the field at +4.
      // The linker resolves these differences without a load-time relocation.
      const MCExpr *Entry = MCSymbolRefExpr::create(EntrySym, Context);
      const MCExpr *Start = MCSymbolRefExpr::create(FuncBegin, Context);
      const MCExpr *Desc = MCSymbolRefExpr::create(DescSymbol, Context);
      OS.emitValue(MCBinaryExpr::createSub(Start, Entry, Context), 4);
      OS.emitValue(MCBinaryExpr::createSub(Desc, Entry, Context), 4);
    }
    OS.popSection();
  }

  if (NamedAtoms)
    setMachOMethodLinkage(OS, DescSymbol, *F);
  OS.emitLabel(DescSymbol);
  // Emit StackMap offset
  MCSymbol *SMSymbol =
      Context.lookupSymbol(".Lstack_map." + FuncName->getName());
  if (SMSymbol == nullptr) {
    // 4: StackMap offset size, 4 bytes
    OS.emitIntValue(0, 4);
  } else {
    const MCExpr *MethodStackMapOffset = MCBinaryExpr::createSub(
        MCSymbolRefExpr::create(SMSymbol, Context),
        MCSymbolRefExpr::create(DescSymbol, Context), Context);
    OS.emitValue(MethodStackMapOffset, 4);
  }
  // Emit Function size.
  assert(FuncBegin && FuncEnd && "recordCurrentFunc checks both labels");
  const MCExpr *FuncSize = MCBinaryExpr::createSub(
      MCSymbolRefExpr::create(FuncEnd, Context),
      MCSymbolRefExpr::create(FuncBegin, Context), Context);
  // 4: FuncSize size, 4 bytes
  OS.emitValue(FuncSize, 4);
  // Emit methodName/directory/filename symbol.
  emitStackTraceInfo(F, FuncName, DescSymbol);
  // Emit EHTable offset.
  // Because the front is 64-bit aligned, it must be placed behind
  // the emitstacktraceinfo.
  emitEHTableOffset(FuncNumber);
  const unsigned ReturnPollOffset =
      IsMachO ? CangjieRuntimeLayout::FuncDescReturnPollOffsetMachO
              : CangjieRuntimeLayout::FuncDescReturnPollOffsetELF;
  OS.emitValueToOffset(
      MCBinaryExpr::createAdd(MCSymbolRefExpr::create(DescSymbol, Context),
                             MCConstantExpr::create(ReturnPollOffset, Context),
                             Context),
      0, SMLoc());
  uint32_t Flags = FuncFlags.lookup(FuncName);
  if (F && needsCJReturnPoll(*F, TT))
    Flags |= CJFuncFlagReturnPoll;
  OS.emitIntValue(Flags, 4);
  if (IsMachO)
    OS.emitIntValue(0, 4); // Keep the next descriptor's ehTable 8-byte aligned.
}

void CJMetadataInfo::emitMethodInfoTable() {
  if (InitMethodTable.empty() && MethodTable.empty() &&
      ComdatMethodTable.empty())
    return;

  if (TT.isOSBinFormatMachO()) {
    OS.switchSection(Context.getMachOSection("__TEXT", "__cjinit_func", 0,
                                             SectionKind::getExecuteOnly()));
    OS.emitLabel(Context.getOrCreateSymbol(".Lcjinit_end"));
  }

  const bool PerFuncELF =
      TT.isOSBinFormatELF() && AP.TM.getFunctionSections();
  auto EmitNonComdatMethod = [&](const MethodEntry &Method) {
    const MCSymbol *FuncSym = std::get<0>(Method);
    if (PerFuncELF) {
      MCSection *MethodSec = Context.getELFSection(
          "cjmeta_methodinfo", ELF::SHT_PROGBITS, ELF::SHF_ALLOC, 0, "", false,
          NextUniqueSecID++, nullptr);
      OS.switchSection(MethodSec);
      OS.emitValueToAlignment(Align(4));
    }
    // 0: FuncName symbol, 1 : FuncBegin symbol
    emitDatas(std::get<4>(Method), FuncSym, std::get<1>(Method),
              // 2: FuncEnd symbol, 3: funcNumber
              std::get<2>(Method), std::get<3>(Method));
  };
  if (!PerFuncELF) {
    OS.switchSection(TD[MethodInfoTableIdx].TableSection);
    if (TT.isOSBinFormatMachO())
      // 8: align size, 8 bytes
      OS.emitValueToAlignment(Align(8));
  }
  // Emit Method info section.
  for (const auto &Method : MethodTable)
    EmitNonComdatMethod(Method);
  // Emit cj-init Method info section.
  for (const auto &Method : InitMethodTable)
    EmitNonComdatMethod(Method);
  // Emit Comdat Method info section.
  for (const auto &Method : ComdatMethodTable) {
    const Function *F = std::get<4>(Method);
    StringRef Group = F->getComdat()->getName();
    MCSection *CJComdatMethodInfoSection = nullptr;
    if (TT.isOSBinFormatELF()) {
      bool IsComdat = F->getComdat()->getSelectionKind() == Comdat::Any;
      CJComdatMethodInfoSection = Context.getELFSection(
          "cjmeta_methodinfo", ELF::SHT_PROGBITS,
          ELF::SHF_ALLOC | ELF::SHF_GROUP, 0, Group, IsComdat,
          NextUniqueSecID++, nullptr);
    } else if (TT.isOSBinFormatCOFF()) {
      CJComdatMethodInfoSection = Context.getCOFFSection(
          ".cjmthd$m",
          COFF::IMAGE_SCN_CNT_INITIALIZED_DATA | COFF::IMAGE_SCN_MEM_READ);
    } else if (TT.isOSBinFormatMachO()) {
      CJComdatMethodInfoSection = Context.getMachOSection(
          "__DATA_CONST", "__cjmethodinfo", 0, SectionKind::getReadOnly());
    } else {
      report_fatal_error("unsupport object format!");
    }
    OS.switchSection(CJComdatMethodInfoSection);
    if (PerFuncELF)
      OS.emitValueToAlignment(Align(4));
    emitDatas(F, std::get<0>(Method), std::get<1>(Method), std::get<2>(Method),
              std::get<3>(Method), F->getComdat()->getName());
  }
}

void CJMetadataInfo::emitGCRoots() {
  if (GCRootTable.empty())
    return;

  OS.switchSection(TD[GCRootsTableIdx].TableSection);
  if (TT.isOSBinFormatMachO())
    // 8: align size, 8 bytes
    OS.emitValueToAlignment(Align(8));

  for (const auto GCRoot : GCRootTable) {
    OS.emitValue(GCRoot, FuncPtrSize);
  }
}

void CJMetadataInfo::emitTypeInfo() {
  for (const auto *TI : InternalTITable)
    AP.emitGlobalVariable(TI);
  for (const auto *TIFields : TIFieldsTable)
    AP.emitGlobalVariable(TIFields);
}

void CJMetadataInfo::emitTypeTemplate() {
  for (const auto *TT : TypeTemplateGVTable)
    AP.emitGlobalVariable(TT);
}

void CJMetadataInfo::emitTypeExt() {
  OS.switchSection(TD[TypeExtTableIdx].TableSection);
  for (const auto *typeExt : TypeExtTable) {
    AP.emitGlobalVariable(typeExt);
  }
}

void CJMetadataInfo::emitMTable() {
  if (MTableTable.empty())
    return;

  for (const auto *MTable : MTableTable) {
    AP.emitGlobalVariable(MTable);
  }
}

void CJMetadataInfo::emitGCFlags() {
  OS.switchSection(TD[GCFlagsIdx].TableSection);
  if (DisableGCSupport || EnableSafepointOnly) {
    OS.emitIntValue(0, 1); // 1: width of uint
  } else {
    OS.emitIntValue(1, 1);
  }

  if (DisableGCSupport || EnableBarrierOnly) {
    OS.emitIntValue(0, 1);
  } else {
    OS.emitIntValue(1, 1);
  }

  // StackMaps always emits the stack-pointer columns.
  OS.emitIntValue(1, 1);
  // V2 boolean stackGrowConfig: 0 = off, 1 = on.
  OS.emitIntValue(EnableStackGrow ? 1 : 0, 1);
  OS.emitIntValue(0x53424A43, 4);
  OS.emitIntValue(1, 4);
  OS.emitIntValue(1, 4);
  OS.addBlankLine();
}

void CJMetadataInfo::emitReflectInfo() {
  if (!ReflectPkgInfoGV.empty()) {
    for (const auto *const PkgGV : ReflectPkgInfoGV)
      AP.emitGlobalVariable(PkgGV);
  }
  if (!ReflectOtherGV.empty() || !ReflectStrGV.empty()) {
    for (const auto *const OtherGV : ReflectOtherGV)
      AP.emitGlobalVariable(OtherGV);

    for (const auto *const StrGV : ReflectStrGV)
      AP.emitGlobalVariable(StrGV);
  }
}

void CJMetadataInfo::emitReflectGenericTI() {
  for (const auto *RGI : ReflectGeneticTI)
    AP.emitGlobalVariable(RGI);
}

void CJMetadataInfo::emitGCTibTable() {
  if (GCTibTable.empty())
    return;

  for (const auto *GCTib : GCTibTable)
    AP.emitGlobalVariable(GCTib);
}

void CJMetadataInfo::emitSubExpr(StringRef Label, const GlobalValue *GV) {
  MCSymbol *CurSymbol = Context.createTempSymbol(Label);
  OS.emitLabel(CurSymbol);
  const MCExpr *CurRefSym = MCSymbolRefExpr::create(CurSymbol, Context);
  const MCExpr *GVRefSym = getGVRefSymbol(GV);
  const MCExpr *Offset = nullptr;
  if (IsMachO) {
    // The subtraction(second operand) in the MAC-O address cannot be a private
    // symbol. We use `gvSym - curSym` to perform the subtraction operation.
    Offset = MCBinaryExpr::createSub(CurRefSym, GVRefSym, Context);
  } else {
    // Emit generic typeinfo offset: long xxx - generic_ti
    Offset = MCBinaryExpr::createSub(GVRefSym, CurRefSym, Context);
  }
  OS.emitValue(Offset, 4);
}

void CJMetadataInfo::emitInnerTypeExtensions() {
  if (InnerTypeExtensions.empty())
    return;

  for (const auto *GV : InnerTypeExtensions)
    AP.emitGlobalVariable(GV);
}

void CJMetadataInfo::emitOuterTypeExtensions() {
  if (OuterTypeExtensions.empty())
    return;
  OS.switchSection(TD[OuterTypeExtensionsIdx].TableSection);
  for (auto *EED : OuterTypeExtensions)
    emitSubExpr("ext_eds", EED);
}

void CJMetadataInfo::emitStaticGenericTI() {
  if (StaticGenericTI.empty())
    return;
  OS.switchSection(TD[StaticGIIdx].TableSection);
  for (const auto *GenericTI : StaticGenericTI)
    emitSubExpr("generic_ti", GenericTI);
}

void CJMetadataInfo::emitGlobalInitFuncTable() {
  if (InitMethodTable.empty() && MethodTable.empty() &&
      ComdatMethodTable.empty())
    return;

  OS.switchSection(TD[GlobalInitFuncIdx].TableSection);
  if (TT.isOSBinFormatMachO())
    // 8: align size, 8 bytes
    OS.emitValueToAlignment(Align(8));
  NamedMDNode *PkgInitFuncMD = M->getNamedMetadata("pkg_init_func");
  std::set<std::string> GlobalInitFuncNameSet;
  std::string GlobalInitFuncName;
  if (PkgInitFuncMD != nullptr) {
    for (unsigned I = 0; I < PkgInitFuncMD->getNumOperands(); I++) {
      MDTuple *PkgInitFuncTuple =
          dyn_cast<MDTuple>(PkgInitFuncMD->getOperand(I));
      GlobalInitFuncName =
          dyn_cast<MDString>(PkgInitFuncTuple->getOperand(0))->getString().str();
      if (IsMachO)
        GlobalInitFuncName = "_" + GlobalInitFuncName;
      GlobalInitFuncNameSet.insert(GlobalInitFuncName);
    }
  }
  auto EmitData = [&](const MCSymbol *FuncSym, const MCSymbol *FuncBegin) {
    std::string FuncName = FuncSym->getName().str();
    if (!GlobalInitFuncNameSet.count(FuncName))
      return;

    OS.emitSymbolValue(FuncBegin, FuncPtrSize);
  };
  for (auto &Method : InitMethodTable)
    EmitData(std::get<0>(Method), std::get<1>(Method));

  for (auto &Method : MethodTable)
    EmitData(std::get<0>(Method), std::get<1>(Method));

  for (auto &Method : ComdatMethodTable)
    EmitData(std::get<0>(Method), std::get<0>(Method));

  OS.addBlankLine();
}

void CJMetadataInfo::emitSDKVersion() {
  auto Version = M->getGlobalVariable("cj.sdk.version", true);
  if (Version == nullptr || Version->isDeclaration())
    return;

  OS.switchSection(TD[SDKVersionIdx].TableSection);
  if (TT.isOSBinFormatMachO())
    // 8: align size, 8 bytes
    OS.emitValueToAlignment(Align(8));
  OS.emitValue(getGVRefSymbol(Version), FuncPtrSize);
}

void CJMetadataInfo::emitStackMaps() {
  if (!(TT.isOSBinFormatELF() && AP.TM.getFunctionSections()))
    OS.switchSection(TD[StackMapTableIdx].TableSection);
  SM.emitCangjieStackMaps(OS);
}

uint32_t getStrPoolDictSplitSize(uint32_t TotalSize) {
  // 10: supposed that TotalSize = SplitSize * n and SplitSize = 10 * n.
  uint32_t DesiredSize = std::sqrt(TotalSize / 10) * 10;
  if (DesiredSize <= StrPoolDictSplitMinSize)
    return StrPoolDictSplitMinSize;

  if (DesiredSize >= StrPoolDictSplitMaxSize)
    return StrPoolDictSplitMaxSize;

  // 100: round the result to be a multiple of one hundred.
  return DesiredSize / 100 * 100;
}

void CJMetadataInfo::emitStringPoolDictTable() {
  if (SplitedMangledStr.Items.empty())
    return;

  OS.switchSection(TD[StringPoolDictTableIdx].TableSection);
  // 8: align size, 8 bytes
  OS.emitValueToAlignment(Align(8));
  // Emit stack trace format flag.
  OS.emitInt8(static_cast<int8_t>(StackTraceFormatFlag.getValue()));

  OS.emitLabel(StrPoolDictOffsetsSym);
  // 4: string pool dict total size, 4 bytes
  OS.emitIntValue(SplitedMangledStr.Items.size(), 4);
  uint32_t StrPoolDictSplitSize =
      getStrPoolDictSplitSize(SplitedMangledStr.Items.size());
  uint32_t NumDicts =
      (SplitedMangledStr.Items.size() - 1) / StrPoolDictSplitSize + 1;
  for (uint32_t I = 1; I <= NumDicts; ++I) {
    MCSymbol *StrPoolDictIdxSym =
        Context.getOrCreateSymbol(StrPoolDict + std::to_string(I));
    // 4: string pool dict offset, 4 bytes
    OS.emitValue(MCBinaryExpr::createSub(
                     MCSymbolRefExpr::create(StrPoolDictIdxSym, Context),
                     MCSymbolRefExpr::create(StrPoolDictOffsetsSym, Context),
                     Context),
                 4);
  }

  uint32_t StrPoolDictIdx = 0;
  for (size_t I = 0; I < SplitedMangledStr.Items.size(); ++I) {
    // Split string pool dict by labels.
    if (I % StrPoolDictSplitSize == 0) {
      MCSymbol *StrPoolDictIdxSym = AP.OutContext.getOrCreateSymbol(
          StrPoolDict + std::to_string(++StrPoolDictIdx));
      OS.emitLabel(StrPoolDictIdxSym);
    }
    std::string Str = SplitedMangledStr.Items[I];
    Str.append(",");
    OS.emitBytes(StringRef(Str.c_str(), Str.length()));
  }
  OS.emitBytes(StringRef("\0", 1));
  OS.addBlankLine();
}

void CJMetadataInfo::emitStringPoolTable() {
  if (String2Symbol.empty())
    return;

  const bool PerFuncELF =
      TT.isOSBinFormatELF() && AP.TM.getFunctionSections();
  if (!PerFuncELF) {
    // method name items
    OS.switchSection(TD[StringPoolTableIdx].TableSection);
    // 8: align size, 8 bytes
    OS.emitValueToAlignment(Align(8));
  }
  for (auto Itr = String2Symbol.begin(), ItrEnd = String2Symbol.end();
       Itr != ItrEnd; ++Itr) {
    if (PerFuncELF) {
      MCSection *StrSec = Context.getELFSection(
          "cjmeta_stringpool", ELF::SHT_PROGBITS, ELF::SHF_ALLOC, 0, "", false,
          NextUniqueSecID++, nullptr);
      OS.switchSection(StrSec);
    }
    OS.emitLabel(Itr->second);
    // append '\0' then emit stringRef
    OS.emitBytes(StringRef(Itr->first.c_str(), Itr->first.length() + 1));
  }
  OS.addBlankLine();
}

void CJMetadataInfo::emitCJMetadata(Module &M) {
  CJMetadataInfo::M = &M;
  recordMetadata();
  init();
  // RW Section
  emitSDKVersion();
  emitStackMaps();
  emitMethodInfoTable();
  emitGlobalInitFuncTable();
  emitStringPoolDictTable();
  emitStringPoolTable();
  emitGCTibTable();
  emitGCRoots();
  emitTypeTemplate();
  emitTypeInfo();
  emitMTable();
  emitInnerTypeExtensions();
  emitOuterTypeExtensions();
  emitStaticGenericTI();
  emitGCFlags();
  emitReflectInfo();
  emitReflectGenericTI();
  emitTypeExt();
  OS.addBlankLine();
}
} // namespace llvm
