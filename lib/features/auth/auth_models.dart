import 'dart:typed_data';

class SiteUser {
  const SiteUser({
    required this.uid,
    required this.name,
    this.group,
    this.mileage,
    this.logout,
  });
  final String uid, name;
  final String? group, mileage;
  final Uri? logout;
  String get owner => 'javbus:user:$uid';
  Map<String, dynamic> toJson() => {
    'uid': uid,
    'name': name,
    'group': group,
    'mileage': mileage,
  };
  factory SiteUser.fromJson(Map<String, dynamic> value) {
    final uid = value['uid'] as String;
    final name = value['name'] as String;
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(uid) || name.isEmpty) {
      throw const FormatException('Invalid account');
    }
    return SiteUser(
      uid: uid,
      name: name,
      group: value['group'] as String?,
      mileage: value['mileage'] as String?,
    );
  }
}

class LoginChallenge {
  const LoginChallenge({
    required this.page,
    required this.action,
    required this.fields,
    required this.questions,
    this.captchaScript,
    this.image,
  });
  final Uri page, action;
  final Map<String, String> fields, questions;
  final Uri? captchaScript;
  final Uint8List? image;
  LoginChallenge withImage(Uint8List value) => LoginChallenge(
    page: page,
    action: action,
    fields: fields,
    questions: questions,
    captchaScript: captchaScript,
    image: value,
  );
}
