# Отправить файл на Boox по USB (MTP): python3 -I tools/boox_send.py <файл> <id папки, Books=17> <имя на Boox>
import ctypes as C, sys, os
L = C.CDLL("/opt/homebrew/lib/libmtp.dylib")
class F(C.Structure): pass
F._fields_ = [("item_id", C.c_uint32), ("parent_id", C.c_uint32), ("storage_id", C.c_uint32),
              ("filename", C.c_char_p), ("filesize", C.c_uint64), ("modificationdate", C.c_long),
              ("filetype", C.c_int), ("next", C.POINTER(F))]
class S(C.Structure): pass
S._fields_ = [("id", C.c_uint32), ("StorageType", C.c_uint16), ("FilesystemType", C.c_uint16),
              ("AccessCapability", C.c_uint16), ("MaxCapacity", C.c_uint64), ("FreeSpaceInBytes", C.c_uint64),
              ("FreeSpaceInObjects", C.c_uint64), ("StorageDescription", C.c_char_p),
              ("VolumeIdentifier", C.c_char_p), ("next", C.POINTER(S)), ("prev", C.POINTER(S))]
class D(C.Structure):
    _fields_ = [("object_bitsize", C.c_uint8), ("params", C.c_void_p), ("usbinfo", C.c_void_p),
                ("storage", C.POINTER(S))]
L.LIBMTP_Init()
L.LIBMTP_Get_First_Device.restype = C.POINTER(D)
dev = L.LIBMTP_Get_First_Device()
assert dev, "нет устройства"
L.LIBMTP_Get_Storage(dev, 0)
sid = dev.contents.storage.contents.id
src, parent, name = sys.argv[1], int(sys.argv[2]), sys.argv[3]
f = F(0, parent, sid, name.encode(), os.path.getsize(src), 0, 0x2C, None)  # 0x2C = UNKNOWN
L.LIBMTP_Send_File_From_File.argtypes = [C.POINTER(D), C.c_char_p, C.POINTER(F), C.c_void_p, C.c_void_p]
rc = L.LIBMTP_Send_File_From_File(dev, src.encode(), C.byref(f), None, None)
print("rc", rc, "id", f.item_id)
if rc: L.LIBMTP_Dump_Errorstack(dev)
L.LIBMTP_Release_Device(dev)
