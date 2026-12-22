Future<bool> faceSupported() async => false;
bool faceHas(String user) => false;
Future<bool> faceEnable(String user, String pin) async => false;
Future<String?> faceOpen(String user) async => null;
Future<bool> faceFollow(String oldUser, String newUser, String pin) async => false;
void faceForget(String user) {}
