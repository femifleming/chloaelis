# CLAP builds through clap-juce-extensions (a git submodule, pinned to a commit: its last tagged release,
# 0.26.0, is from 2022 and predates JUCE 8 / 9).
#
#   include(cmake/Clap.cmake)           (after JUCE)
#   clap_add (<juce target> <clap id> <features...>)    ->  <target>_CLAP, artefact <target>_artefacts/<config>/CLAP/<name>.clap
#
# The wrapper of clap-juce-extensions only describes mono and stereo ports (anything wider trips an assertion
# and leaves the port's type unset). The copy compiled here is patched while CMake configures: a bus with an
# Ambisonic layout is published as a CLAP "ambisonic" port, with the clap.ambisonic extension saying ACN /
# SN3D, and any other width as a port of that many plain channels; a port is paired for in-place processing
# only with one of the same width; and text a host hands back for a parameter is read as UTF-8 (as CLAP says),
# so names like "Ton-Würfel" round-trip. The submodule itself is left untouched.

if(NOT DEFINED CLAP_JUCE_EXTENSIONS_DIR)
    set(CLAP_JUCE_EXTENSIONS_DIR "${CMAKE_CURRENT_LIST_DIR}/../third_party/clap-juce-extensions")
endif()
if(NOT EXISTS "${CLAP_JUCE_EXTENSIONS_DIR}/CMakeLists.txt")
    message(FATAL_ERROR "clap-juce-extensions is missing: run  git submodule update --init --recursive")
endif()

if(NOT TARGET clap_juce_sources)
    add_subdirectory("${CLAP_JUCE_EXTENSIONS_DIR}" "${CMAKE_BINARY_DIR}/clap-juce-extensions" EXCLUDE_FROM_ALL)

    set(_cw_src "${CLAP_JUCE_EXTENSIONS_DIR}/src/wrapper")
    set(_cw_out "${CMAKE_BINARY_DIR}/clap-wrapper")
    file(READ "${_cw_src}/clap-juce-wrapper.cpp" _cw)

    function(_clap_patch from to)
        string(FIND "${_cw}" "${from}" _at)
        if(_at EQUAL -1)
            message(FATAL_ERROR "Clap.cmake: the clap-juce-extensions wrapper has changed, the patch no longer fits (looking for: ${from})")
        endif()
        string(REPLACE "${from}" "${to}" _r "${_cw}")
        set(_cw "${_r}" PARENT_SCOPE)
    endfunction()

    _clap_patch("        // For now we only support mono or stereo buses
        jassert(busDefaultLayout == juce::AudioChannelSet::mono() ||
                busDefaultLayout == juce::AudioChannelSet::stereo());"
"        // (patched by Clap.cmake: any width; an Ambisonic bus becomes an ambisonic port, below)")

    _clap_patch("        else
            jassertfalse; // @TODO: implement CLAP_PORT_SURROUND and CLAP_PORT_AMBISONIC through
                          // extensions"
"        else
            info->port_type = busDefaultLayout.getAmbisonicOrder() >= 0 ? CLAP_PORT_AMBISONIC : nullptr;")

    _clap_patch("        if (processor->getBus(!isInput, (int)index) != nullptr)"
"        // (patched by Clap.cmake: only a bus of the same width on the other side can share the buffer)
        if (processor->getBus(!isInput, (int)index) != nullptr &&
            processor->getBus(!isInput, (int)index)->getDefaultLayout().size() == busDefaultLayout.size())")

    _clap_patch("pbi, pbi.processorParam->getValueForText(display));"
"pbi, pbi.processorParam->getValueForText(juce::String::fromUTF8(display)));   // (patched by Clap.cmake: CLAP text is UTF-8)")

    _clap_patch("    bool implementsAudioPorts() const noexcept override { return true; }"
"    // (patched by Clap.cmake) clap.ambisonic: every Ambisonic port is ACN / SN3D (AmbiX)
    static bool cjeAmbiSupported(const clap_plugin_t *, const clap_ambisonic_config_t *c) noexcept
    {
        return c != nullptr && c->ordering == CLAP_AMBISONIC_ORDERING_ACN &&
               c->normalization == CLAP_AMBISONIC_NORMALIZATION_SN3D;
    }
    static bool cjeAmbiGet(const clap_plugin_t *p, bool isInput, uint32_t index,
                           clap_ambisonic_config_t *c) noexcept
    {
        auto &self = static_cast<ClapJuceWrapper &>(from(p));
        auto *bus = self.processor->getBus(isInput, (int)index);
        if (c == nullptr || bus == nullptr || bus->getDefaultLayout().getAmbisonicOrder() < 0)
            return false;
        c->ordering = CLAP_AMBISONIC_ORDERING_ACN;
        c->normalization = CLAP_AMBISONIC_NORMALIZATION_SN3D;
        return true;
    }
    const void *extension(const char *id) noexcept override
    {
        static const clap_plugin_ambisonic_t ambisonic{cjeAmbiSupported, cjeAmbiGet};
        if (!strcmp(id, CLAP_EXT_AMBISONIC) || !strcmp(id, CLAP_EXT_AMBISONIC_COMPAT))
            return &ambisonic;
        return nullptr;
    }

    bool implementsAudioPorts() const noexcept override { return true; }")

    file(WRITE "${_cw_out}/clap-juce-wrapper.cpp.new" "${_cw}")
    configure_file("${_cw_out}/clap-juce-wrapper.cpp.new" "${_cw_out}/clap-juce-wrapper.cpp" COPYONLY)
    configure_file("${_cw_src}/clap-juce-mac.mm" "${_cw_out}/clap-juce-mac.mm" COPYONLY)   # (it includes the .cpp beside it)
    if(APPLE)
        set_property(TARGET clap_juce_sources PROPERTY INTERFACE_SOURCES "${_cw_out}/clap-juce-mac.mm")
    else()
        set_property(TARGET clap_juce_sources PROPERTY INTERFACE_SOURCES "${_cw_out}/clap-juce-wrapper.cpp")
    endif()
endif()

function(clap_add target id)
    clap_juce_extensions_plugin(TARGET ${target}
        CLAP_ID "${id}"
        CLAP_FEATURES ${ARGN})
    # (so that  <target>_All  builds it too)
    if(TARGET ${target}_All)
        add_dependencies(${target}_All ${target}_CLAP)
    endif()
endfunction()
