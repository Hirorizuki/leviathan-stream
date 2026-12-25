import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/data/media_storage.dart';

/// Pilih foto dari galeri, atur potongan bulat, unggah, lalu pasang.
/// Mengembalikan false bila pengguna membatalkan.
///
/// Foto yang lama tidak dihapus: pesan chat lama masih menunjuk ke URL-nya.
Future<bool> changeAvatar() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return false;
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 2048,
    maxHeight: 2048,
  );
  if (picked == null) return false;
  final cropped = await ImageCropper().cropImage(
    sourcePath: picked.path,
    aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
    maxWidth: 512,
    maxHeight: 512,
    compressQuality: 85,
    uiSettings: [
      AndroidUiSettings(
        toolbarTitle: 'Atur foto profil',
        toolbarColor: Colors.black,
        toolbarWidgetColor: Colors.white,
        cropStyle: CropStyle.circle,
        initAspectRatio: CropAspectRatioPreset.square,
        lockAspectRatio: true,
        hideBottomControls: true,
      ),
    ],
  );
  if (cropped == null) return false;
  final url = await MediaStorage.instance.upload(File(cropped.path), 'avatar');
  await user.updatePhotoURL(url);
  await user.reload();
  await FirebaseFirestore.instance.collection('users').doc(user.uid).update({
    'photoUrl': url,
    'updatedAt': FieldValue.serverTimestamp(),
  });
  return true;
}

/// Latar belakang profil: potongan persegi panjang 11:5 dari galeri.
Future<bool> changeCover() async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return false;
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 2048,
    maxHeight: 2048,
  );
  if (picked == null) return false;
  final cropped = await ImageCropper().cropImage(
    sourcePath: picked.path,
    aspectRatio: const CropAspectRatio(ratioX: 11, ratioY: 5),
    maxWidth: 1100,
    maxHeight: 500,
    compressQuality: 80,
    uiSettings: [
      AndroidUiSettings(
        toolbarTitle: 'Atur latar profil',
        toolbarColor: Colors.black,
        toolbarWidgetColor: Colors.white,
        lockAspectRatio: true,
        hideBottomControls: true,
      ),
    ],
  );
  if (cropped == null) return false;
  final url = await MediaStorage.instance.upload(File(cropped.path), 'cover');
  await _setCover(uid, url);
  return true;
}

Future<void> removeCover() async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid != null) await _setCover(uid, null);
}

Future<void> _setCover(String uid, String? url) =>
    FirebaseFirestore.instance.collection('users').doc(uid).update({
      'coverUrl': url,
      'updatedAt': FieldValue.serverTimestamp(),
    });
