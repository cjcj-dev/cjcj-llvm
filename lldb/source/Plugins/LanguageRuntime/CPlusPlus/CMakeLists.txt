if(NOT DEFINED CANGJIE_ROOT)
  set(CANGJIE_ROOT ${CMAKE_SOURCE_DIR}/../../cangjie)
endif()
include_directories(${CANGJIE_ROOT}/include)

add_lldb_library(lldbPluginCPPRuntime PLUGIN
  CommandObjectCPlusPlus.cpp
  CPPLanguageRuntime.cpp
  ItaniumABIRuntime.cpp
  VerboseTrapFrameRecognizer.cpp

  LINK_LIBS
    lldbBreakpoint
    lldbCore
    lldbInterpreter
    lldbPluginTypeSystemClang
    lldbSymbol
    lldbTarget
    lldbValueObject
  CLANG_LIBS
    clangCodeGen
)
