// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'chat.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ChatAdapter extends TypeAdapter<Chat> {
  @override
  final int typeId = 0;

  @override
  Chat read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return Chat(
      id: fields[0] as String,
      title: fields[1] as String,
      createdAt: fields[2] as DateTime,
      visible: fields[3] as bool,
      domainId: fields[4] as String?,
      tag: fields[5] as String?,
      classificationConfirmed: fields[6] == null ? false : fields[6] as bool,
      severity: fields[7] as int?,
      summary: fields[8] as String?,
      updatedAt: fields[9] as DateTime?,
      symptoms: fields[10] == null
          ? const []
          : (fields[10] as List).cast<String>(),
      // Entries saved before multiple topics existed have none.
      otherDomainIds: fields[11] == null
          ? const []
          : (fields[11] as List).cast<String>(),
      otherTags: fields[12] == null
          ? const []
          : (fields[12] as List).cast<String>(),
      continuesId: fields[13] as String?,
      // Entries saved before conditions existed have no links.
      conditionLinks: fields[14] == null
          ? const {}
          : (fields[14] as Map).cast<String, String>(),
      guesses: fields[15] == null
          ? const []
          : (fields[15] as List).cast<String>(),
      ratings: fields[16] == null
          ? const {}
          : (fields[16] as Map).cast<String, int>(),
    );
  }

  @override
  void write(BinaryWriter writer, Chat obj) {
    writer
      ..writeByte(17)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.title)
      ..writeByte(2)
      ..write(obj.createdAt)
      ..writeByte(3)
      ..write(obj.visible)
      ..writeByte(4)
      ..write(obj.domainId)
      ..writeByte(5)
      ..write(obj.tag)
      ..writeByte(6)
      ..write(obj.classificationConfirmed)
      ..writeByte(7)
      ..write(obj.severity)
      ..writeByte(8)
      ..write(obj.summary)
      ..writeByte(9)
      ..write(obj.updatedAt)
      ..writeByte(10)
      ..write(obj.symptoms)
      ..writeByte(11)
      ..write(obj.otherDomainIds)
      ..writeByte(12)
      ..write(obj.otherTags)
      ..writeByte(13)
      ..write(obj.continuesId)
      ..writeByte(14)
      ..write(obj.conditionLinks)
      ..writeByte(15)
      ..write(obj.guesses)
      ..writeByte(16)
      ..write(obj.ratings);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
