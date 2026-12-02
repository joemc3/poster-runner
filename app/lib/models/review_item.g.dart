// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'review_item.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ReviewItemAdapter extends TypeAdapter<ReviewItem> {
  @override
  final int typeId = 2;

  @override
  ReviewItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ReviewItem(
      id: fields[0] as String,
      kind: fields[1] as ReviewKind,
      scanText: fields[2] as String,
      scannedAt: fields[3] as DateTime,
      posterNumber: fields[4] as String?,
      earlierReleaseAt: fields[5] as DateTime?,
      earlierReleaseBadge: fields[6] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, ReviewItem obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.kind)
      ..writeByte(2)
      ..write(obj.scanText)
      ..writeByte(3)
      ..write(obj.scannedAt)
      ..writeByte(4)
      ..write(obj.posterNumber)
      ..writeByte(5)
      ..write(obj.earlierReleaseAt)
      ..writeByte(6)
      ..write(obj.earlierReleaseBadge);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReviewItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class ReviewKindAdapter extends TypeAdapter<ReviewKind> {
  @override
  final int typeId = 3;

  @override
  ReviewKind read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return ReviewKind.posterWithoutBadge;
      case 1:
        return ReviewKind.badgeTimedOut;
      case 2:
        return ReviewKind.alreadyReleased;
      default:
        return ReviewKind.posterWithoutBadge;
    }
  }

  @override
  void write(BinaryWriter writer, ReviewKind obj) {
    switch (obj) {
      case ReviewKind.posterWithoutBadge:
        writer.writeByte(0);
        break;
      case ReviewKind.badgeTimedOut:
        writer.writeByte(1);
        break;
      case ReviewKind.alreadyReleased:
        writer.writeByte(2);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReviewKindAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
