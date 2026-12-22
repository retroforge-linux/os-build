// retroforge-jpeg: a Godot extension with one class,
//
//   RetroForgeJpeg.decode(bytes: PackedByteArray) -> Image
//
// a JPEG as an RGBA8 Image, decoded by the image's libturbojpeg. Godot's own loader is the same
// library built without its NEON code (modules/jpg/SCsub lists no SIMD source), and gives RGB8, which
// making a texture then converts to RGBA8 on the main thread. The pixels are the same, bit for bit
// (tests/test-jpeg-decoder.sh). Pocket Max, 2026-12-22, inside OGUI: a 300x450 card 5.2 -> 2.8 ms on
// the worker and 1.06 -> 0.75 ms on the main thread, a 1920x620 hero 20.7 -> 12.1 and 4.2 -> 2.2 ms.
//
// null for anything it does not decode cleanly (no JPEG, a damaged one, CMYK): the caller then asks
// Godot's loader, which decides as it always has. Thread-safe: no state is shared between calls.
//
// libturbojpeg is opened, not linked: it takes nothing to build, and an image without the library just
// has no RetroForgeJpeg class. The same when Godot's Image.create_from_data() has another signature.
#include <dlfcn.h>
#include <stdint.h>
#include <string.h>

#include "gdextension_interface.h"

// libturbojpeg's 2.x API, which 3.x keeps (turbojpeg.h).
typedef void *tjhandle;
enum { TJPF_RGBA = 7 };
static tjhandle (*tj_init)(void);
static int (*tj_header)(tjhandle, const unsigned char *, unsigned long, int *, int *, int *, int *);
static int (*tj_decompress)(tjhandle, const unsigned char *, unsigned long, unsigned char *, int, int, int, int, int);
static int (*tj_destroy)(tjhandle);

// Godot's own types, by their size (extension_api.json, 64-bit).
typedef uint64_t StringName;
typedef uint64_t String;
typedef struct { uint64_t opaque[2]; } PackedByteArray;
enum { IMAGE_FORMAT_RGBA8 = 5, PROPERTY_USAGE_DEFAULT = 6 };
#define HASH_CREATE_FROM_DATA 299398494
#define HASH_BYTES_SIZE 3173160232
#define HASH_BYTES_RESIZE 848867239
#define MAX_PIXELS (1 << 26)  // 256 MB of RGBA8

static GDExtensionClassLibraryPtr library;
static GDExtensionInterfaceStringNameNewWithLatin1Chars string_name_new;
static GDExtensionInterfacePackedByteArrayOperatorIndex bytes_at;
static GDExtensionInterfacePackedByteArrayOperatorIndexConst bytes_at_const;
static GDExtensionInterfaceObjectMethodBindPtrcall method_ptrcall;
static GDExtensionInterfaceRefGetObject ref_get;
static GDExtensionInterfaceRefSetObject ref_set;
static GDExtensionInterfaceClassdbGetMethodBind get_method_bind;
static GDExtensionInterfaceClassdbRegisterExtensionClass6 register_class;
static GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
static GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
static GDExtensionInterfaceVariantGetPtrBuiltinMethod get_builtin_method;
static GDExtensionPtrDestructor string_name_free, bytes_free;
static GDExtensionPtrConstructor bytes_new;
static GDExtensionPtrBuiltInMethod bytes_size, bytes_resize;
static GDExtensionVariantFromTypeConstructorFunc variant_from_object;
static GDExtensionTypeFromVariantConstructorFunc bytes_from_variant;
static GDExtensionMethodBindPtr image_create_from_data;
static int registered;

// *ref (a Ref<Image>) is the picture, or null.
static void decode(const PackedByteArray *jpeg, void **ref)
{
	*ref = NULL;
	int64_t length = 0;
	bytes_size((GDExtensionTypePtr)jpeg, NULL, &length, 0);
	if (length < 4)
		return;
	const uint8_t *source = bytes_at_const(jpeg, 0);
	tjhandle tj = tj_init();
	if (!tj)
		return;
	int width = 0, height = 0, subsampling = 0, colorspace = 0;
	if (tj_header(tj, source, (unsigned long)length, &width, &height, &subsampling, &colorspace) != 0
			|| width <= 0 || height <= 0 || (int64_t)width * height > MAX_PIXELS) {
		tj_destroy(tj);
		return;
	}
	PackedByteArray pixels;
	bytes_new(&pixels, NULL);
	int64_t size = (int64_t)width * height * 4, error = 0;
	const void *resize_args[] = {&size};
	bytes_resize(&pixels, resize_args, &error, 1);
	if (error == 0 && tj_decompress(tj, source, (unsigned long)length, bytes_at(&pixels, 0), width, 0, height, TJPF_RGBA, 0) == 0) {
		int64_t w = width, h = height, format = IMAGE_FORMAT_RGBA8;
		GDExtensionBool mipmaps = 0;
		const void *args[] = {&w, &h, &mipmaps, &format, &pixels};
		method_ptrcall(image_create_from_data, NULL, args, ref);
	}
	bytes_free(&pixels);
	tj_destroy(tj);
}

static void decode_call(void *userdata, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr *args, GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError *error)
{
	(void)userdata;
	(void)instance;
	if (count != 1) {
		error->error = count < 1 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
		error->expected = 1;
		return;
	}
	PackedByteArray jpeg;
	void *ref;
	bytes_from_variant(&jpeg, (GDExtensionVariantPtr)args[0]);
	decode(&jpeg, &ref);
	bytes_free(&jpeg);
	GDExtensionObjectPtr image = ref ? ref_get(&ref) : NULL;
	variant_from_object(result, &image);  // takes its own reference
	if (ref)
		ref_set(&ref, NULL);
	error->error = GDEXTENSION_CALL_OK;
}

static void decode_ptrcall(void *userdata, GDExtensionClassInstancePtr instance, const GDExtensionConstTypePtr *args, GDExtensionTypePtr result)
{
	(void)userdata;
	(void)instance;
	void *ref;
	decode(args[0], &ref);
	ref_set(result, ref ? ref_get(&ref) : NULL);
	if (ref)
		ref_set(&ref, NULL);
}

static void free_instance(void *userdata, GDExtensionClassInstancePtr instance)
{
	(void)userdata;
	(void)instance;
}

static void initialize(void *userdata, GDExtensionInitializationLevel level)
{
	(void)userdata;
	if (level != GDEXTENSION_INITIALIZATION_SCENE)
		return;
	enum { CLASS, PARENT, IMAGE, CREATE, SIZE, RESIZE, DECODE, BYTES, EMPTY, NAMES };
	static const char *const text[NAMES] = {"RetroForgeJpeg", "Object", "Image", "create_from_data", "size", "resize", "decode", "bytes", ""};
	StringName name[NAMES];
	String no_hint = 0;  // an empty String
	for (int i = 0; i < NAMES; i++)
		string_name_new(&name[i], text[i], 0);
	image_create_from_data = get_method_bind(&name[IMAGE], &name[CREATE], HASH_CREATE_FROM_DATA);
	bytes_size = get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, &name[SIZE], HASH_BYTES_SIZE);
	bytes_resize = get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, &name[RESIZE], HASH_BYTES_RESIZE);
	if (image_create_from_data && bytes_size && bytes_resize) {
		GDExtensionClassCreationInfo6 info;
		memset(&info, 0, sizeof info);
		info.is_abstract = 1;  // one static method, no instances
		info.is_exposed = 1;
		info.free_instance_func = free_instance;
		register_class(library, &name[CLASS], &name[PARENT], &info);
		GDExtensionPropertyInfo returns = {GDEXTENSION_VARIANT_TYPE_OBJECT, &name[EMPTY], &name[IMAGE], 0, &no_hint, PROPERTY_USAGE_DEFAULT};
		GDExtensionPropertyInfo takes = {GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, &name[BYTES], &name[EMPTY], 0, &no_hint, PROPERTY_USAGE_DEFAULT};
		GDExtensionClassMethodArgumentMetadata metadata = GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE;
		GDExtensionClassMethodInfo method;
		memset(&method, 0, sizeof method);
		method.name = &name[DECODE];
		method.call_func = decode_call;
		method.ptrcall_func = decode_ptrcall;
		method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
		method.has_return_value = 1;
		method.return_value_info = &returns;
		method.argument_count = 1;
		method.arguments_info = &takes;
		method.arguments_metadata = &metadata;
		register_method(library, &name[CLASS], &method);
		registered = 1;
	}
	for (int i = 0; i < NAMES; i++)
		string_name_free(&name[i]);
}

static void deinitialize(void *userdata, GDExtensionInitializationLevel level)
{
	(void)userdata;
	if (level != GDEXTENSION_INITIALIZATION_SCENE || !registered)
		return;
	StringName name;
	string_name_new(&name, "RetroForgeJpeg", 0);
	unregister_class(library, &name);
	string_name_free(&name);
	registered = 0;
}

static int open_turbojpeg(void)
{
	void *lib = dlopen("libturbojpeg.so.0", RTLD_NOW | RTLD_LOCAL);
	if (!lib)
		return 0;
	*(void **)&tj_init = dlsym(lib, "tjInitDecompress");
	*(void **)&tj_header = dlsym(lib, "tjDecompressHeader3");
	*(void **)&tj_decompress = dlsym(lib, "tjDecompress2");
	*(void **)&tj_destroy = dlsym(lib, "tjDestroy");
	return tj_init && tj_header && tj_decompress && tj_destroy;
}

__attribute__((visibility("default"))) GDExtensionBool retroforge_jpeg_init(GDExtensionInterfaceGetProcAddress get, GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init)
{
	library = lib;
#define GET(variable, type, name) ((variable = (type)(void *)get(name)) != NULL)
	GDExtensionInterfaceVariantGetPtrConstructor constructor;
	GDExtensionInterfaceVariantGetPtrDestructor destructor;
	GDExtensionInterfaceGetVariantFromTypeConstructor from_type;
	GDExtensionInterfaceGetVariantToTypeConstructor to_type;
	if (!open_turbojpeg()
			|| !GET(string_name_new, GDExtensionInterfaceStringNameNewWithLatin1Chars, "string_name_new_with_latin1_chars")
			|| !GET(bytes_at, GDExtensionInterfacePackedByteArrayOperatorIndex, "packed_byte_array_operator_index")
			|| !GET(bytes_at_const, GDExtensionInterfacePackedByteArrayOperatorIndexConst, "packed_byte_array_operator_index_const")
			|| !GET(method_ptrcall, GDExtensionInterfaceObjectMethodBindPtrcall, "object_method_bind_ptrcall")
			|| !GET(ref_get, GDExtensionInterfaceRefGetObject, "ref_get_object")
			|| !GET(ref_set, GDExtensionInterfaceRefSetObject, "ref_set_object")
			|| !GET(get_method_bind, GDExtensionInterfaceClassdbGetMethodBind, "classdb_get_method_bind")
			|| !GET(register_class, GDExtensionInterfaceClassdbRegisterExtensionClass6, "classdb_register_extension_class6")
			|| !GET(register_method, GDExtensionInterfaceClassdbRegisterExtensionClassMethod, "classdb_register_extension_class_method")
			|| !GET(unregister_class, GDExtensionInterfaceClassdbUnregisterExtensionClass, "classdb_unregister_extension_class")
			|| !GET(get_builtin_method, GDExtensionInterfaceVariantGetPtrBuiltinMethod, "variant_get_ptr_builtin_method")
			|| !GET(constructor, GDExtensionInterfaceVariantGetPtrConstructor, "variant_get_ptr_constructor")
			|| !GET(destructor, GDExtensionInterfaceVariantGetPtrDestructor, "variant_get_ptr_destructor")
			|| !GET(from_type, GDExtensionInterfaceGetVariantFromTypeConstructor, "get_variant_from_type_constructor")
			|| !GET(to_type, GDExtensionInterfaceGetVariantToTypeConstructor, "get_variant_to_type_constructor"))
		return 0;
	bytes_new = constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0);
	bytes_free = destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
	string_name_free = destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
	variant_from_object = from_type(GDEXTENSION_VARIANT_TYPE_OBJECT);
	bytes_from_variant = to_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
	init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
	init->initialize = initialize;
	init->deinitialize = deinitialize;
	return 1;
}
