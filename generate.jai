#import "Bindings_Generator";
#import "Basic";
#import "File";
#import "String";
#import "BuildCpp";
#import "File_Utilities";
#import "Compiler";
#import "Hash_Table";

#run build();

DECLARATIONS_TO_OMIT :: string.[
    // We have custom declarations for these in module.jai:
    "FMOD_VECTOR",
    // "FMOD_STUDIO_EVENTDESCRIPTION",
    // "FMOD_STUDIO_EVENTINSTANCE",
    "FMOD_BOOL",
];
STRUCT_RENAMES :: [2]string.[
    string.["FMOD_STUDIO_EVENTDESCRIPTION", "Event_Description"],
    string.["FMOD_STUDIO_EVENTINSTANCE", "Event_Instance"],
    string.["FMOD_STUDIO_BANK", "Studio_Bank"],
    string.["FMOD_STUDIO_SYSTEM", "Studio_System"],
    string.["FMOD_SYSTEM", "Core_System"],
];

TYPEDEF_ENUM_TO_ENUM_PREFIX :: [2]string.[
    string.["FMOD_DEBUG_FLAGS", "FMOD_DEBUG"],
    string.["FMOD_MEMORY_TYPE", "FMOD_MEMORY"],
    string.["FMOD_INITFLAGS", "FMOD_INIT"],
    string.["FMOD_DRIVER_STATE", "FMOD_DRIVER_STATE"],
    string.["FMOD_TIMEUNIT", "FMOD_TIMEUNIT"],
    string.["FMOD_SYSTEM_CALLBACK_TYPE", "FMOD_SYSTEM_CALLBACK"],
    string.["FMOD_CHANNELMASK", "FMOD_CHANNELMASK"],

    string.["FMOD_STUDIO_INITFLAGS", "FMOD_STUDIO_INIT"],
    string.["FMOD_STUDIO_PARAMETER_FLAGS", "FMOD_STUDIO_PARAMETER"],
    string.["FMOD_STUDIO_SYSTEM_CALLBACK_TYPE", "FMOD_STUDIO_SYSTEM_CALLBACK"],
    string.["FMOD_STUDIO_EVENT_CALLBACK_TYPE", "FMOD_STUDIO_EVENT_CALLBACK"],
    string.["FMOD_STUDIO_LOAD_BANK_FLAGS", "FMOD_STUDIO_LOAD_BANK"],
    string.["FMOD_STUDIO_COMMANDCAPTURE_FLAGS", "FMOD_STUDIO_COMMANDCAPTURE"],
    string.["FMOD_STUDIO_COMMANDREPLAY_FLAGS", "FMOD_STUDIO_COMMANDREPLAY"],

    string.["FMOD_OUTPUT_METHOD", "FMOD_OUTPUT_METHOD"],
];

build :: () {

    set_build_options_dc(.{do_output=false});

    options := get_build_options();

    if !generate_bindings() {
        compiler_set_workspace_status(.FAILED);
        return;
    }
}

generate_bindings :: () -> bool {
    success: bool;

    output_filename: string;
    opts: Generate_Bindings_Options;
    {
        using opts;

        #if OS == .WINDOWS {
            output_filename = "windows.jai";

            WINDOWS_FOOTER :: #string EOS
            EOS

            header = WINDOWS_HEADER;
            footer = WINDOWS_FOOTER;
            array_add(*library_search_paths, "bin/win");
            array_add(*opts.libraries, .{filename="fmod"});
            array_add(*opts.libraries, .{filename="fmodstudio"});
        } else #if OS == .MACOS {
            output_filename = "macos.jai";

            header = MACOS_HEADER;
            footer = MACOS_FOOTER;
            generate_library_declarations = false;

            array_add(*library_search_paths, "bin/osx");
            array_add(*opts.libraries, .{filename="libfmod"});
            array_add(*opts.libraries, .{filename="libfmodstudio"});
        } else #if OS == .LINUX {
            output_filename = "linux.jai";

            header = LINUX_HEADER;
            footer = LINUX_FOOTER;
            array_add(*library_search_paths, "bin/linux");
            array_add(*opts.libraries, .{filename="libfmod"});
            array_add(*opts.libraries, .{filename="libfmodstudio"});
        }

        array_add(*include_paths, tprint("%fmod/core/include", #filepath));
        array_add(*include_paths, tprint("%fmod/studio/include", #filepath));

        array_add(*source_files, tprint("%fmod/core/include/fmod.h", #filepath));
        array_add(*source_files, tprint("%fmod/core/include/fmod_codec.h", #filepath));
        array_add(*source_files, tprint("%fmod/core/include/fmod_common.h", #filepath));
        array_add(*source_files, tprint("%fmod/core/include/fmod_dsp_effects.h", #filepath));
        array_add(*source_files, tprint("%fmod/core/include/fmod_dsp.h", #filepath));
        array_add(*source_files, tprint("%fmod/core/include/fmod_errors.h", #filepath));
        array_add(*source_files, tprint("%fmod/core/include/fmod_output.h", #filepath));

        array_add(*source_files, tprint("%fmod/studio/include/fmod_studio.h", #filepath));

        for TYPEDEF_ENUM_TO_ENUM_PREFIX {
            array_add(*generate_enums_from_macros_with_prefixes, it[1]);
        }

        //array_add(*strip_prefixes, "FMOD_STUDIO");
        //array_add(*strip_prefixes, "FMOD");

        header = sprint("%\n%", header, COMMON_HEADER);
        footer = sprint("%\n\n//\n// Common footer\n//\n\n%", footer, COMMON_FOOTER);

        strip_enum_prefixes = false;
        generate_compile_time_struct_checks = false;

        visitor = my_visitor;
    }

    success = generate_bindings(opts, output_filename);
    return success;
}

prefixes_to_keep: [..]string;
enums_for_typedefs: Table(string, *Enum);

my_visitor :: (decl: *Declaration, parent_decl: *Declaration) -> Declaration_Visit_Result {

    // The parent check is because if we have a struct to keep we want
    // everything inside it to stay even if the names aren't to keep, and
    // so we only apply this check on top-level declarations.
    if prefixes_to_keep.count && !parent_decl {

        found := false;

        for prefixes_to_keep {
            if begins_with(decl.name, it) {
                found = true;
                break;
            }
        }

        if !found {
            decl.decl_flags |= .OMIT_FROM_OUTPUT;
            return .STOP;
        }
    }

    // FMOD has "typedef ints" for each enum. but we want to just use the enums directly,
    // so we get nice type safety, and .unary dots, etc.
    //
    // Look for declarations inside functions (i.e., arguments) or structs (i.e., fields)
    get_associated_enum_name :: (name: string) -> bool, string {
        for TYPEDEF_ENUM_TO_ENUM_PREFIX {
            if it[0] != name continue;
            return true, it[1];
        }
        return false, "";
    }

    if !parent_decl {
        if array_find(DECLARATIONS_TO_OMIT, decl.name) {
            decl.decl_flags |= .OMIT_FROM_OUTPUT;
            return .STOP;
        }

        if decl.kind == .TYPEDEF {
            old_name := decl.name;
            if old_name {
                found, new_name := get_associated_enum_name(old_name);
                if found {
                    for context.generator.global_scope.members {
                        if it.kind != .ENUM  || it.name != new_name     continue;

                        en := cast(*Enum)it;

                        // Don't output the integer typedef
                        decl.decl_flags |= .OMIT_FROM_OUTPUT;

                        print("% -> %\n", en.output_name, old_name);
                        en.output_name = old_name;

                        // Keep the comment, if there is one:
                        if decl.comment.text && !en.comment.text {
                            en.comment = decl.comment;
                        }

                        table_add(*enums_for_typedefs, old_name, en);
                        break;
                    }
                }
            }
        }
    }

    if decl.kind == .STRUCT {
        for STRUCT_RENAMES {
            if decl.output_name == it[0] {
                decl.output_name = it[1];
            }
        }
    }

    if decl.kind == .FUNCTION {
        func := cast(*Function)decl;

        if begins_with(func.output_name, "FMOD_STUDIO_") {
            advance(*func.output_name, 12);
        } else if begins_with(func.output_name, "FMOD_") {
            advance(*func.output_name, 5);
        }

        // for type.arguments {
        //     arg_type := find_underlying_type(it.type);
        //     print("%: %\n", it.name, <<arg_type);
        // }
    }

    return .RECURSE;
}

WINDOWS_FOOTER :: #string EOS
fmod :: #library,no_dll "bin/win/fmod";
fmodstudio :: #library,no_dll "bin/win/fmodstudio";
EOS

MACOS_FOOTER :: #string EOS
libfmod :: #library "bin/osx/libfmod";
libfmodstudio :: #library,no_dll "bin/osx/libfmodstudio";
EOS

LINUX_FOOTER :: #string EOS
EOS

COMMON_FOOTER :: #string EOS
EOS


WINDOWS_HEADER :: #string EOS
EOS

MACOS_HEADER :: #string EOS
EOS

LINUX_HEADER :: #string EOS
EOS

COMMON_HEADER :: #string EOF
/*
File=fmod_errors.h
*/

FMOD_ErrorString :: (errcode: FMOD_RESULT) -> string {
    if errcode == {
        case .FMOD_OK;                            return "No errors.";
        case .FMOD_ERR_BADCOMMAND;                return "Tried to call a function on a data type that does not allow this type of functionality (ie calling Sound::lock on a streaming sound).";
        case .FMOD_ERR_CHANNEL_ALLOC;             return "Error trying to allocate a channel.";
        case .FMOD_ERR_CHANNEL_STOLEN;            return "The specified channel has been reused to play another sound.";
        case .FMOD_ERR_DMA;                       return "DMA Failure.  See debug output for more information.";
        case .FMOD_ERR_DSP_CONNECTION;            return "DSP connection error.  Connection possibly caused a cyclic dependency or connected dsps with incompatible buffer counts.";
        case .FMOD_ERR_DSP_DONTPROCESS;           return "DSP return code from a DSP process query callback.  Tells mixer not to call the process callback and therefore not consume CPU.  Use this to optimize the DSP graph.";
        case .FMOD_ERR_DSP_FORMAT;                return "DSP Format error.  A DSP unit may have attempted to connect to this network with the wrong format, or a matrix may have been set with the wrong size if the target unit has a specified channel map.";
        case .FMOD_ERR_DSP_INUSE;                 return "DSP is already in the mixer's DSP network. It must be removed before being reinserted or released.";
        case .FMOD_ERR_DSP_NOTFOUND;              return "DSP connection error.  Couldn't find the DSP unit specified.";
        case .FMOD_ERR_DSP_RESERVED;              return "DSP operation error.  Cannot perform operation on this DSP as it is reserved by the system.";
        case .FMOD_ERR_DSP_SILENCE;               return "DSP return code from a DSP process query callback.  Tells mixer silence would be produced from read, so go idle and not consume CPU.  Use this to optimize the DSP graph.";
        case .FMOD_ERR_DSP_TYPE;                  return "DSP operation cannot be performed on a DSP of this type.";
        case .FMOD_ERR_FILE_BAD;                  return "Error loading file.";
        case .FMOD_ERR_FILE_COULDNOTSEEK;         return "Couldn't perform seek operation.  This is a limitation of the medium (ie netstreams) or the file format.";
        case .FMOD_ERR_FILE_DISKEJECTED;          return "Media was ejected while reading.";
        case .FMOD_ERR_FILE_EOF;                  return "End of file unexpectedly reached while trying to read essential data (truncated?).";
        case .FMOD_ERR_FILE_ENDOFDATA;            return "End of current chunk reached while trying to read data.";
        case .FMOD_ERR_FILE_NOTFOUND;             return "File not found.";
        case .FMOD_ERR_FORMAT;                    return "Unsupported file or audio format.";
        case .FMOD_ERR_HEADER_MISMATCH;           return "There is a version mismatch between the FMOD header and either the FMOD Studio library or the FMOD Low Level library.";
        case .FMOD_ERR_HTTP;                      return "A HTTP error occurred. This is a catch-all for HTTP errors not listed elsewhere.";
        case .FMOD_ERR_HTTP_ACCESS;               return "The specified resource requires authentication or is forbidden.";
        case .FMOD_ERR_HTTP_PROXY_AUTH;           return "Proxy authentication is required to access the specified resource.";
        case .FMOD_ERR_HTTP_SERVER_ERROR;         return "A HTTP server error occurred.";
        case .FMOD_ERR_HTTP_TIMEOUT;              return "The HTTP request timed out.";
        case .FMOD_ERR_INITIALIZATION;            return "FMOD was not initialized correctly to support this function.";
        case .FMOD_ERR_INITIALIZED;               return "Cannot call this command after System::init.";
        case .FMOD_ERR_INTERNAL;                  return "An error occured in the FMOD system. Use the logging version of FMOD for more information.";
        case .FMOD_ERR_INVALID_FLOAT;             return "Value passed in was a NaN, Inf or denormalized float.";
        case .FMOD_ERR_INVALID_HANDLE;            return "An invalid object handle was used.";
        case .FMOD_ERR_INVALID_PARAM;             return "An invalid parameter was passed to this function.";
        case .FMOD_ERR_INVALID_POSITION;          return "An invalid seek position was passed to this function.";
        case .FMOD_ERR_INVALID_SPEAKER;           return "An invalid speaker was passed to this function based on the current speaker mode.";
        case .FMOD_ERR_INVALID_SYNCPOINT;         return "The syncpoint did not come from this sound handle.";
        case .FMOD_ERR_INVALID_THREAD;            return "Tried to call a function on a thread that is not supported.";
        case .FMOD_ERR_INVALID_VECTOR;            return "The vectors passed in are not unit length, or perpendicular.";
        case .FMOD_ERR_MAXAUDIBLE;                return "Reached maximum audible playback count for this sound's soundgroup.";
        case .FMOD_ERR_MEMORY;                    return "Not enough memory or resources.";
        case .FMOD_ERR_MEMORY_CANTPOINT;          return "Can't use FMOD_OPENMEMORY_POINT on non PCM source data, or non mp3/xma/adpcm data if FMOD_CREATECOMPRESSEDSAMPLE was used.";
        case .FMOD_ERR_NEEDS3D;                   return "Tried to call a command on a 2d sound when the command was meant for 3d sound.";
        case .FMOD_ERR_NEEDSHARDWARE;             return "Tried to use a feature that requires hardware support.";
        case .FMOD_ERR_NET_CONNECT;               return "Couldn't connect to the specified host.";
        case .FMOD_ERR_NET_SOCKET_ERROR;          return "A socket error occurred.  This is a catch-all for socket-related errors not listed elsewhere.";
        case .FMOD_ERR_NET_URL;                   return "The specified URL couldn't be resolved.";
        case .FMOD_ERR_NET_WOULD_BLOCK;           return "Operation on a non-blocking socket could not complete immediately.";
        case .FMOD_ERR_NOTREADY;                  return "Operation could not be performed because specified sound/DSP connection is not ready.";
        case .FMOD_ERR_OUTPUT_ALLOCATED;          return "Error initializing output device, but more specifically, the output device is already in use and cannot be reused.";
        case .FMOD_ERR_OUTPUT_CREATEBUFFER;       return "Error creating hardware sound buffer.";
        case .FMOD_ERR_OUTPUT_DRIVERCALL;         return "A call to a standard soundcard driver failed, which could possibly mean a bug in the driver or resources were missing or exhausted.";
        case .FMOD_ERR_OUTPUT_FORMAT;             return "Soundcard does not support the specified format.";
        case .FMOD_ERR_OUTPUT_INIT;               return "Error initializing output device.";
        case .FMOD_ERR_OUTPUT_NODRIVERS;          return "The output device has no drivers installed.  If pre-init, FMOD_OUTPUT_NOSOUND is selected as the output mode.  If post-init, the function just fails.";
        case .FMOD_ERR_PLUGIN;                    return "An unspecified error has been returned from a plugin.";
        case .FMOD_ERR_PLUGIN_MISSING;            return "A requested output, dsp unit type or codec was not available.";
        case .FMOD_ERR_PLUGIN_RESOURCE;           return "A resource that the plugin requires cannot be allocated or found. (ie the DLS file for MIDI playback)";
        case .FMOD_ERR_PLUGIN_VERSION;            return "A plugin was built with an unsupported SDK version.";
        case .FMOD_ERR_RECORD;                    return "An error occurred trying to initialize the recording device.";
        case .FMOD_ERR_REVERB_CHANNELGROUP;       return "Reverb properties cannot be set on this channel because a parent channelgroup owns the reverb connection.";
        case .FMOD_ERR_REVERB_INSTANCE;           return "Specified instance in FMOD_REVERB_PROPERTIES couldn't be set. Most likely because it is an invalid instance number or the reverb doesn't exist.";
        case .FMOD_ERR_SUBSOUNDS;                 return "The error occurred because the sound referenced contains subsounds when it shouldn't have, or it doesn't contain subsounds when it should have.  The operation may also not be able to be performed on a parent sound.";
        case .FMOD_ERR_SUBSOUND_ALLOCATED;        return "This subsound is already being used by another sound, you cannot have more than one parent to a sound.  Null out the other parent's entry first.";
        case .FMOD_ERR_SUBSOUND_CANTMOVE;         return "Shared subsounds cannot be replaced or moved from their parent stream, such as when the parent stream is an FSB file.";
        case .FMOD_ERR_TAGNOTFOUND;               return "The specified tag could not be found or there are no tags.";
        case .FMOD_ERR_TOOMANYCHANNELS;           return "The sound created exceeds the allowable input channel count.  This can be increased using the 'maxinputchannels' parameter in System::setSoftwareFormat.";
        case .FMOD_ERR_TRUNCATED;                 return "The retrieved string is too long to fit in the supplied buffer and has been truncated.";
        case .FMOD_ERR_UNIMPLEMENTED;             return "Something in FMOD hasn't been implemented when it should be. Contact support.";
        case .FMOD_ERR_UNINITIALIZED;             return "This command failed because System::init or System::setDriver was not called.";
        case .FMOD_ERR_UNSUPPORTED;               return "A command issued was not supported by this object.  Possibly a plugin without certain callbacks specified.";
        case .FMOD_ERR_VERSION;                   return "The version number of this file format is not supported.";
        case .FMOD_ERR_EVENT_ALREADY_LOADED;      return "The specified bank has already been loaded.";
        case .FMOD_ERR_EVENT_LIVEUPDATE_BUSY;     return "The live update connection failed due to the game already being connected.";
        case .FMOD_ERR_EVENT_LIVEUPDATE_MISMATCH; return "The live update connection failed due to the game data being out of sync with the tool.";
        case .FMOD_ERR_EVENT_LIVEUPDATE_TIMEOUT;  return "The live update connection timed out.";
        case .FMOD_ERR_EVENT_NOTFOUND;            return "The requested event, parameter, bus or vca could not be found.";
        case .FMOD_ERR_STUDIO_UNINITIALIZED;      return "The Studio::System object is not yet initialized.";
        case .FMOD_ERR_STUDIO_NOT_LOADED;         return "The specified resource is not loaded, so it can't be unloaded.";
        case .FMOD_ERR_INVALID_STRING;            return "An invalid string was passed to this function.";
        case .FMOD_ERR_ALREADY_LOCKED;            return "The specified resource is already locked.";
        case .FMOD_ERR_NOT_LOCKED;                return "The specified resource is not locked, so it can't be unlocked.";
        case .FMOD_ERR_RECORD_DISCONNECTED;       return "The specified recording driver has been disconnected.";
        case .FMOD_ERR_TOOMANYSAMPLES;            return "The length provided exceeds the allowable limit.";
        case;                                     return "Unknown error.";
    };
}
EOF
